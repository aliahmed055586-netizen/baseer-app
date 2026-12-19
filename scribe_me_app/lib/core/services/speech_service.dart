import 'dart:async';
import 'package:flutter/foundation.dart' show ValueNotifier;

import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'app_logger.dart';

/// Live speech recognition for barge-in during a session.
///
/// Wraps `speech_to_text` so the rest of the app never touches the plugin's
/// lifecycle: initialisation failures, missing Arabic locales and recognition
/// errors all degrade to "no barge-in" with a log line, never to a crash or a
/// silent hang. The microphone staying open while the assistant talks is the whole
/// point — the echo guard in [BargeInPolicy] is what keeps it from interrupting
/// itself.
class SpeechService {
  SpeechService({SpeechToText? recognizer})
    : _speech = recognizer ?? SpeechToText();

  final SpeechToText _speech;

  bool _available = false;
  bool _initialized = false;
  Timer? _restart;
  // Let Android detect end of speech. A plugin pauseFor also starts a
  // countdown before *any* words, cutting off the user every 1.6 seconds.
  Duration? _pause;
  Timer? _watchdog;
  int _attempt = 0;
  bool _opening = false;
  bool _single = false;
  Timer? _finalGrace;
  final _uptime = Stopwatch();
  int _shortEnds = 0;
  bool _heardWords = false;
  bool get opening => _opening;
  bool _triedGenericArabic = false;
  final failure = ValueNotifier<String?>(null);
  Future<bool>? _starting;
  int _session = 0;
  final listeningState = ValueNotifier<bool>(false);
  bool get _listening => listeningState.value;
  set _listening(bool value) => listeningState.value = value;
  bool _keepAlive = false;
  bool _listeningWhenPaused = false;
  String _localeId = 'ar_EG';
  String? _lastError;
  int _results = 0;
  int _interruptions = 0;
  int _restarts = 0;
  DateTime? _restartWindow;

  /// How long to wait before reopening the microphone. Too short and the plugin
  /// refuses (its previous session is still finishing); too long and the user
  /// speaks into a deaf app.
  static const Duration restartDelay = Duration(milliseconds: 400);

  /// A hard ceiling on restarts, so a broken recogniser cannot spin the CPU
  /// forever in the background.
  static const int maxRestartsPerMinute = 30;

  /// Arabic dialects, most likely first: the app's users speak Egyptian Arabic,
  /// and a recogniser configured for MSA transcribes "عاوز أشغل" as nonsense.
  static const List<String> preferredLocales = ['ar_EG', 'ar_SA'];

  bool get keepAlive => _keepAlive;
  int get restartCount => _restarts;

  /// Fired for every partial and final result: (text, isFinal).
  void Function(String text, bool isFinal)? onResult;

  /// Fired the moment the recogniser reports speech (used as the barge-in trigger
  /// before any words are even available).
  void Function()? onSpeechDetected;

  bool get isAvailable => _available;
  bool get isListening => _listening;
  bool get isInitialized => _initialized;
  String get localeId => _localeId;
  String? get lastError => _lastError;
  int get resultCount => _results;
  int get interruptionCount => _interruptions;

  /// Initialises the recogniser and picks the best available Arabic locale.
  /// Returns false (with a log line) when recognition is unusable on this device.
  Future<bool> init({String preferred = 'ar_EG'}) {
    if (_initialized && _available) return Future.value(true);
    return _starting ??= _initialize(preferred).whenComplete(() {
      _starting = null;
    });
  }

  Future<bool> _initialize(String preferred) async {
    try {
      _available = await _speech.initialize(
        onError: (error) {
          if (!_keepAlive) return;
          _watchdog?.cancel();
          _opening = false;
          _lastError = '${error.errorMsg} (permanent=${error.permanent})';
          AppLogger.instance.log('stt', 'recognition error: $_lastError');
          _listening = false;
          // Android marks even transient network and audio-focus errors permanent.
          final code = error.errorMsg;
          if (_single) {
            _keepAlive = false;
            _finalGrace?.cancel();
            if (!recoverable(code)) failure.value = code;
            return;
          }
          if (code.startsWith('error_language_') && !_triedGenericArabic) {
            _triedGenericArabic = true;
            _localeId = _localeId == 'ar_SA' ? 'ar_EG' : 'ar_SA';
            _scheduleRestart(code);
          } else if (recoverable(code) || (!error.permanent &&
              !code.startsWith('error_language_') && code != 'error_permission')) {
            _scheduleRestart(code);
          } else {
            _keepAlive = false;
            _restart?.cancel();
            failure.value = code;
          }
        },
        onStatus: (status) {
          AppLogger.instance.log('stt', 'status: $status');
          if (!_keepAlive) return;
          if (status == 'listening') {
            _opening = false;
            _listening = true;
            _lastError = null;
            _watchdog?.cancel();
            _restart?.cancel();
            _uptime..reset()..start();
            if (_single) {
              _watchdog = Timer(const Duration(seconds: 12), () => unawaited(cancel()));
            }
          } else if (status == 'done' || status == 'notListening') {
            _watchdog?.cancel();
            _opening = false;
            _listening = false;
            if (_single) {
              // Some devices emit notListening before their final transcript.
              // Leave that callback connected briefly, but never reopen the mic.
              _finalGrace ??= Timer(const Duration(milliseconds: 1400), () {
                _keepAlive = false;
              });
              return;
            }
            // Android's recogniser ends its session on the first pause; without a
            // restart, "always listening" would last one sentence.
            _scheduleRestart(status);
          }
        },
      );
      if (!_available) {
        _lastError = 'recognizer_unavailable';
        AppLogger.instance.log('stt', 'recogniser unavailable on this device');
        return false;
      }
      _localeId = await _resolveLocale(preferred).timeout(
        const Duration(seconds: 2), onTimeout: () => preferred);
      _initialized = true;
      AppLogger.instance.log('stt', 'ready (locale $_localeId)');
      return true;
    } on Object catch (e) {
      _available = false;
      _lastError = '$e';
      AppLogger.instance.log('stt', 'initialise failed: $e');
      return false;
    }
  }

  /// Reopens the microphone after the recogniser ends its own session.
  ///
  /// Rate-limited: a recogniser that fails instantly (no mic permission, no
  /// language pack) would otherwise restart hundreds of times a minute.
  void _scheduleRestart(String reason) {
    if (!_keepAlive || _single) return;
    if (_restart?.isActive == true) {
      // An error may follow the end-of-session event. Update the retry delay
      // but keep it a single attempt in the rate limit.
      if (!reason.startsWith('error_') || _restarts >= maxRestartsPerMinute) return;
      _restart?.cancel();
      if (_restarts > 0) _restarts--;
    }
    final now = DateTime.now();
    if (_restartWindow == null ||
        now.difference(_restartWindow!) > const Duration(minutes: 1)) {
      _restartWindow = now;
      _restarts = 0;
    }
    if (_restarts >= maxRestartsPerMinute) {
      AppLogger.instance.log(
        'stt',
        'restart cap reached ($reason) — cooling down',
      );
      _restart = Timer(const Duration(minutes: 1) - now.difference(_restartWindow!) + restartDelay, () {
        if (_keepAlive && !_listening && !_single) unawaited(listen());
      });
      return;
    }
    // A busy engine may emit error, notListening and done back-to-back.
    // Count the attempt only once, not every notification from that attempt.
    if (_uptime.isRunning) {
      _uptime.stop();
      _shortEnds = !_heardWords && _uptime.elapsedMilliseconds < 1500
          ? (_shortEnds + 1).clamp(0, 5).toInt() : 0;
    }
    _restarts++;
    AppLogger.instance.log('stt', 'restart $_restarts after $reason');
    final minimum = _shortEnds < 2 ? restartDelay : Duration(seconds: 1 << (_shortEnds - 2));
    final delay = reason == 'error_too_many_requests'
        ? const Duration(seconds: 15)
        : reason.startsWith('error_network') || reason.startsWith('error_server')
          ? const Duration(seconds: 3) : restartDelay;
    _restart = Timer(delay > minimum ? delay : minimum, () {
      if (_keepAlive && !_listening && !_single) unawaited(listen());
    });
  }

  /// Prefers Egyptian Arabic, then Saudi, then any Arabic, then the device
  /// default — a session that cannot barge-in in Arabic is still better than one
  /// that cannot barge-in at all.
  Future<String> _resolveLocale(String preferred) async {
    try {
      final locales = await _speech.locales();
      final ids = locales.map((l) => l.localeId).toList();
      for (final candidate in [preferred, ...preferredLocales]) {
        for (final id in ids) {
          if (id.replaceAll('-', '_').toLowerCase() ==
              candidate.replaceAll('-', '_').toLowerCase())
            return id;
        }
      }
      final arabic = ids
          .where((id) => id.toLowerCase().startsWith('ar'))
          .toList();
      if (arabic.isNotEmpty) {
        AppLogger.instance.log(
          'stt',
          'no preferred Arabic locale; using ${arabic.first} of $ids',
        );
        return arabic.first;
      }
      // Android often enumerates only installed offline languages.
      // Never silently switch Egyptian commands to the phone's English locale.
      return preferred;
    } on Object catch (e) {
      AppLogger.instance.log('stt', 'locale lookup failed: $e');
      return preferred;
    }
  }

  /// Opens the microphone. Safe to call repeatedly; a no-op while already listening.
  static bool recoverable(String code) => const {
    'error_client', 'error_network', 'error_network_timeout', 'error_server',
    'error_server_disconnected', 'error_audio_error', 'error_too_many_requests',
    'error_no_match', 'error_speech_timeout', 'error_busy', 'error_recognizer_busy',
  }.contains(code);

  void _armWatchdog(int attempt) {
    _watchdog?.cancel();
    // Do not cancel a healthy recogniser simply because the room is quiet.
    _watchdog = Timer(const Duration(seconds: 3), () async {
      if (!_keepAlive || attempt != _attempt) return;
      // A rejected listen() can complete normally with no status callback.
      _attempt++;
      _opening = false;
      _listening = false;
      try {
        await _speech.cancel().timeout(const Duration(seconds: 1));
      } on Object { /* still reopen after a missing platform response */ }
      if (attempt + 1 != _attempt) return;
      if (_single) {
        _keepAlive = false;
        failure.value = 'start_timeout';
      } else {
        _scheduleRestart('watchdog');
      }
    });
  }

  Future<void> listenOnce() => _open(single: true);

  Future<void> listen({Duration? forDuration, Duration? pauseFor}) =>
      _open(single: false, forDuration: forDuration, pauseFor: pauseFor);

  Future<void> _open({required bool single, Duration? forDuration, Duration? pauseFor}) async {
    final session = _session;
    if (!_initialized) await init();
    if (!_available || _listening || _opening || session != _session) return;
    _restart?.cancel();
    _finalGrace?.cancel();
    _finalGrace = null;
    _single = single;
    _heardWords = false;
    if (!_keepAlive) {
      failure.value = null;
      _triedGenericArabic = false;
      _restartWindow = null;
      _restarts = 0;
      _shortEnds = 0;
    }
    _pause = pauseFor ?? (_keepAlive ? _pause : null);
    _keepAlive = true;
    final attempt = ++_attempt;
    _opening = true;
    _armWatchdog(attempt);
    try {
      await _speech.listen(
        onResult: (SpeechRecognitionResult result) {
          if (session != _session || attempt != _attempt || !_keepAlive) return;
          _results++;
          final text = result.recognizedWords;
          if (_single && result.finalResult) unawaited(cancel());
          if (text.trim().isNotEmpty) {
            _heardWords = true;
            onResult?.call(text, result.finalResult);
          }
        },
        onSoundLevelChange: (_) {
          if (_keepAlive && attempt == _attempt) onSpeechDetected?.call();
        },
        listenOptions: SpeechListenOptions(
          partialResults: true,
          cancelOnError: false,
          listenMode: ListenMode.dictation,
          // 7.5 moved locale/timing onto the options object; passing them on
          // `listen()` is deprecated.
          localeId: _localeId,
          listenFor: forDuration ?? const Duration(minutes: 10),
          pauseFor: _pause,
        ),
      ).timeout(const Duration(seconds: 4));
      AppLogger.instance.log('stt', 'listening ($_localeId)');
    } on Object catch (e) {
      if (attempt != _attempt) return;
      _watchdog?.cancel();
      _opening = false;
      _listening = false;
      _lastError = '$e';
      AppLogger.instance.log('stt', 'listen failed: $e');
      if (_single) {
        _keepAlive = false;
        failure.value = 'listen_failed';
      } else if (session == _session) {
        _scheduleRestart('listen failed');
      }
    }
  }

  /// Closes the microphone (used while the assistant must not hear itself).
  ///
  /// Clears the keep-alive flag first: an intentional stop must not be undone by
  /// the auto-restart a moment later.
  Future<void> stop() async {
    _session++;
    _finalGrace?.cancel();
    _attempt++;
    _watchdog?.cancel();
    _opening = false;
    _restart?.cancel();
    _keepAlive = false;
    if (!_available) return;
    _listening = false;
    try {
      await _speech.cancel().timeout(const Duration(seconds: 1));
    } on Object catch (e) {
      AppLogger.instance.log('stt', 'stop failed: $e');
    }
  }

  /// Drop the current utterance without acting on it.
  Future<void> cancel() async {
    _session++;
    _finalGrace?.cancel();
    _attempt++;
    _watchdog?.cancel();
    _opening = false;
    _restart?.cancel();
    _keepAlive = false;
    _listening = false;
    try {
      await _speech.cancel().timeout(const Duration(seconds: 1));
    } on Object catch (e) {
      AppLogger.instance.log('stt', 'cancel failed: $e');
    }
  }

  /// Closes the mic for TTS-free silence (paused narration) but remembers whether
  /// it was open, so [restore] can put it back exactly as it was.
  Future<void> pauseListening() async {
    _listeningWhenPaused = _listening;
    if (_listening) await stop();
  }

  Future<void> restoreListening() async {
    if (_listeningWhenPaused) {
      _listeningWhenPaused = false;
      await listen();
    }
  }

  void noteInterruption() {
    _interruptions++;
    AppLogger.instance.log('stt', 'barge-in #$_interruptions');
  }

  Future<void> dispose() async {
    await cancel();
    _available = false;
    _initialized = false;
  }
}
