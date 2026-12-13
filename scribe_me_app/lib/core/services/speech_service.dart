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
  Duration _pause = const Duration(milliseconds: 1600);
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
          _lastError = '${error.errorMsg} (permanent=${error.permanent})';
          AppLogger.instance.log('stt', 'recognition error: $_lastError');
          _listening = false;
          // A permanent error means this microphone will not work; anything else
          // ("no match", "speech timeout", "busy") is routine in continuous
          // listening and must not leave the app silently deaf.
          // Android may flag end-of-silence as permanent for this session,
          // not the whole app. Never retry permission or language failures.
          if (!error.permanent || recoverable(error.errorMsg)) {
            _scheduleRestart('error ${error.errorMsg}');
          } else {
            _keepAlive = false;
          }
        },
        onStatus: (status) {
          AppLogger.instance.log('stt', 'status: $status');
          if (status == 'done' || status == 'notListening') {
            _listening = false;
            // Android's recogniser ends its session on the first pause; without a
            // restart, "always listening" would last one sentence.
            _scheduleRestart(status);
          }
        },
      );
      if (!_available) {
        AppLogger.instance.log('stt', 'recogniser unavailable on this device');
        return false;
      }
      _localeId = await _resolveLocale(preferred);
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
    if (!_keepAlive || _restart?.isActive == true) return;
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
        if (_keepAlive && !_listening) unawaited(listen());
      });
      return;
    }
    _restarts++;
    AppLogger.instance.log('stt', 'restart $_restarts after $reason');
    _restart = Timer(restartDelay, () {
      if (_keepAlive && !_listening) unawaited(listen());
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
      final system = await _speech.systemLocale();
      return system?.localeId ?? preferred;
    } on Object catch (e) {
      AppLogger.instance.log('stt', 'locale lookup failed: $e');
      return preferred;
    }
  }

  /// Opens the microphone. Safe to call repeatedly; a no-op while already listening.
  static bool recoverable(String code) => const {
    'error_no_match', 'error_speech_timeout', 'error_busy', 'error_recognizer_busy',
  }.contains(code);

  Future<void> listen({Duration? forDuration, Duration? pauseFor}) async {
    final session = _session;
    if (!_initialized) await init();
    if (!_available || _listening || session != _session) return;
    _restart?.cancel();
    if (!_keepAlive) {
      _restartWindow = null;
      _restarts = 0;
    }
    _pause = pauseFor ?? _pause;
    _keepAlive = true;
    try {
      _listening = true;
      await _speech.listen(
        onResult: (SpeechRecognitionResult result) {
          if (session != _session || !_keepAlive) return;
          _results++;
          final text = result.recognizedWords;
          if (text.trim().isNotEmpty) {
            onResult?.call(text, result.finalResult);
          }
        },
        onSoundLevelChange: (_) => onSpeechDetected?.call(),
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
      );
      AppLogger.instance.log('stt', 'listening ($_localeId)');
    } on Object catch (e) {
      _listening = false;
      _lastError = '$e';
      AppLogger.instance.log('stt', 'listen failed: $e');
      if (session == _session) _scheduleRestart('listen failed');
    }
  }

  /// Closes the microphone (used while the assistant must not hear itself).
  ///
  /// Clears the keep-alive flag first: an intentional stop must not be undone by
  /// the auto-restart a moment later.
  Future<void> stop() async {
    _session++;
    _restart?.cancel();
    _keepAlive = false;
    if (!_available || !_listening) return;
    _listening = false;
    try {
      await _speech.stop();
    } on Object catch (e) {
      AppLogger.instance.log('stt', 'stop failed: $e');
    }
  }

  /// Drop the current utterance without acting on it.
  Future<void> cancel() async {
    _session++;
    _restart?.cancel();
    _keepAlive = false;
    _listening = false;
    try {
      await _speech.cancel();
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
