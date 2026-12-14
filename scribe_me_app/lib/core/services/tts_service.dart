import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'app_logger.dart';
import 'azure_tts_player.dart';
import 'baseer_prompts.dart';
import 'scene_clips.dart';
import 'egyptian_speech_chunker.dart';
import 'tts_voice_selector.dart';

/// Voice guidance + narration playback for assistive flows
/// (guided camera prompts, screen-share status, described video, Live Assist).
///
/// Speech is the *primary* output channel for blind / low-vision users, so this
/// service is deliberately loud in logcat: engine bind, available languages,
/// the locale actually used, and every `speak()` failure are logged. A missing
/// language or a dead engine falls back to the device default voice rather than
/// going silently mute — silence here is indistinguishable from a bug.
class TtsService {
  TtsService({AzureTtsPlayer? neural}) : _neural = neural;
  final AzureTtsPlayer? _neural;
  bool get hasPrompts => _neural != null;
  DateTime? _lastWarning;
  String _lastOutput = '';
  String get lastOutput => _lastOutput;
  Future<bool>? _binding;

  final FlutterTts _tts = FlutterTts();

  /// Covers both fetching and playback; late engine callbacks cannot clear it.
  final ValueNotifier<bool> speaking = ValueNotifier<bool>(false);

  final audible = ValueNotifier<bool>(false);
  bool _engineReady = false;

  bool _muted = false;

  int _stopGeneration = 0;
  String? _lastError;
  String _activeLocale = '';
  int _spokenUtterances = 0;

  /// Locale used when a caller does not name one. Live Assist sets this to
  /// Arabic as soon as the screen opens, so speech never depends on the device
  /// locale; other features keep the English default.
  String _defaultLocale = 'ar-EG';

  /// The Arabic dialect this device can actually speak, chosen at [init] with
  /// Egyptian first. Every `ar`-ish request resolves through it.
  String? _arabicLocale;

  /// The chosen voice entry, re-applied after a language switch (some engines reset
  /// the voice when `setLanguage` is called).
  Map<String, String>? _arabicVoice;

  /// Egyptian voices on Google TTS run fast; slowing the rate is what makes the
  /// dialect intelligible without dragging. Pitch stays 1.0 — a shifted pitch is
  /// the quickest way to make Arabic sound synthetic.
  static const double arabicRate = 0.45;
  static const double defaultRate = 0.5;
  static const double pitch = 1.0;

  /// The dialect in use, e.g. `ar-EG` (null until [init] has run).
  String? get arabicLocale => _arabicLocale;
  String? get arabicVoiceName => _arabicVoice?['name'];

  /// Finds the best Arabic voice on this device and adopts it.
  ///
  /// Egyptian Arabic first, then Saudi, then any Arabic — and when there is none,
  /// it says so plainly: an English voice reading Arabic text is the failure this
  /// whole class exists to prevent, and it should never be silent.
  Future<void> _selectArabicVoice(List<Object?> languages) async {
    try {
      final voices = await _tts.getVoices;
      final choice = TtsVoiceSelector.pick(
        voices is List ? voices : const [],
        languages,
      );
      if (choice == null) {
        _arabicLocale = null;
        _arabicVoice = null;
        AppLogger.instance.log(
          'tts',
          'NO ARABIC VOICE on this device — install one in system TTS settings',
        );
        return;
      }
      _arabicLocale = choice.localeId;
      _arabicVoice = choice.voice;
      await _tts.setLanguage(choice.localeId);
      if (choice.voice != null) {
        // setVoice is the only way to choose between two voices of the same locale.
        await _tts.setVoice(choice.voice!);
      }
      final available = await _tts.isLanguageAvailable(choice.localeId);
      AppLogger.instance.log(
        'tts',
        'arabic voice → ${choice.localeId}'
            '${choice.voiceName == null ? '' : ' (${choice.voiceName})'}'
            ' · ${choice.reason} · available=$available',
      );
    } on Object catch (e) {
      AppLogger.instance.log('tts', 'voice selection failed: $e');
    }
  }

  /// Sets the locale used for utterances that do not pass `localeCode`.
  void setDefaultLocale(String? languageCode) {
    _defaultLocale = _locale(languageCode);
    AppLogger.instance.log('tts', 'default locale set to $_defaultLocale');
  }

  String get defaultLocale => _defaultLocale;

  /// True once the platform engine answered a bind handshake.
  bool get isEngineReady => _engineReady;
  String? get lastError => _lastError;

  /// Locale currently bound on the engine ('' before the first [useLanguage]).
  String get activeLocale => _activeLocale;

  /// How many utterances were handed to the engine this process.
  int get spokenUtterances => _spokenUtterances;

  /// Binds the platform TTS engine and logs what it found.
  ///
  /// Safe to call on every utterance: the work happens once. On a device whose
  /// engine is missing (bare AOSP images / emulators) this reports
  /// `engine=<null>` plus an explicit "NO TTS ENGINE" line so a silent assistant
  /// can be told apart from an unwired one.
  Future<bool> init({bool force = false}) async {
    if (_engineReady && !force) return true;
    return _binding ??= _bind().timeout(const Duration(seconds: 3), onTimeout: () => false).whenComplete(() {
      _binding = null;
    });
  }

  Future<bool> _bind() async {
    _activeLocale = '';
    try {
      final engines = await _tts.getEngines;
      final defaultEngine = await _tts.getDefaultEngine;
      final languages = await _tts.getLanguages;
      final engineCount = engines is List ? engines.length : 0;
      final languageCount = languages is List ? languages.length : 0;
      AppLogger.instance.log(
        'tts',
        'engine=$defaultEngine engines=$engineCount languages=$languageCount',
      );
      if (engineCount == 0) {
        _engineReady = false;
        _lastError = 'no_tts_engine';
        AppLogger.instance.log(
          'tts',
          'NO TTS ENGINE installed — speech cannot start; install/enable a '
              'system TTS (e.g. Google Speech Services) to hear narration',
        );
        return false;
      }
      await _tts.setVolume(
        1.0,
      ); // flutter_tts speaks on STREAM_MUSIC by default
      // Pick the dialect before the first utterance: an assistant that starts in the
      // wrong Arabic, or in English, has already failed the user it is for.
      await _selectArabicVoice(languages);
      await _tts.setSpeechRate(
        _arabicLocale == null ? defaultRate : arabicRate,
      );
      await _tts.setPitch(pitch);
      await _tts.awaitSpeakCompletion(true);
      // A late completion callback has no utterance id. Only the generation
      // that called speak may clear the shared speaking flag.
      _tts.setErrorHandler((message) {
        _lastError = '$message';
      });
      _engineReady = true;
      _lastError = null;
      AppLogger.instance.log(
        'tts',
        'engine bound (volume=1.0 rate=${_arabicLocale == null ? defaultRate : arabicRate} '
            'pitch=$pitch)',
      );
    } on Object catch (e) {
      _engineReady = false;
      _lastError = '$e';
      AppLogger.instance.log('tts', 'engine bind failed: $e');
    }
    return _engineReady;
  }

  /// Binds [localeCode] (an app language such as `ar` / `en`, or a full BCP-47
  /// tag) and returns the locale actually in use afterwards.
  ///
  /// A locale with no installed voice is not fatal: the engine keeps its previous
  /// (or device default) voice so the assistant still speaks, and the downgrade
  /// is logged.
  Future<String> useLanguage(String? localeCode) async {
    final wanted = _locale(localeCode);
    if (wanted == _activeLocale && _engineReady) return wanted;
    if (!await init()) return _activeLocale.isEmpty ? wanted : _activeLocale;
    try {
      var chosen = wanted;
      final available = await _tts.isLanguageAvailable(wanted);
      if (available != true && !wanted.startsWith('ar')) {
        chosen = await _fallbackLocale(wanted);
        AppLogger.instance.log(
          'tts',
          'language $wanted not installed (available=$available) — using $chosen',
        );
      }
      if (wanted.startsWith('ar') && _arabicLocale != null)
        chosen = _arabicLocale!;
      await _tts.setLanguage(chosen);
      if (chosen == _arabicLocale && _arabicVoice != null)
        await _tts.setVoice(_arabicVoice!);
      _activeLocale = chosen;
      AppLogger.instance.log(
        'tts',
        'language=$chosen (requested=$wanted available=${available == true})',
      );
      return chosen;
    } on Object catch (e) {
      _lastError = '$e';
      AppLogger.instance.log('tts', 'setLanguage($wanted) failed: $e');
      return _activeLocale.isEmpty ? wanted : _activeLocale;
    }
  }

  /// Prefers an installed English voice, then the device default voice locale.
  Future<String> _fallbackLocale(String wanted) async {
    for (final candidate in const ['en-US', 'en-GB', 'en']) {
      try {
        if (await _tts.isLanguageAvailable(candidate) == true) return candidate;
      } on Object catch (_) {
        // keep trying
      }
    }
    try {
      final voice = await _tts.getDefaultVoice;
      final locale = voice is Map
          ? (voice['locale'] ?? voice['language'])
          : null;
      if (locale is String && locale.isNotEmpty) return locale;
    } on Object catch (_) {
      // fall through to the requested tag; the engine will use its own default
    }
    return wanted;
  }

  Future<bool> speak(String text, {String? localeCode}) =>
      speakWhileCurrent(text, localeCode: localeCode);

  Future<bool> announce(String text, {String? localeCode}) =>
      speakWhileCurrent(text, localeCode: localeCode);

  static Duration estimateSpeech(String text) =>
      Duration(milliseconds: 5000 + text.length * 160);

  /// Latest utterance wins across all screens. Scene freshness is checked after
  /// fetching and loading audio, not just when putting the text on the queue.
  Future<bool> speakWhileCurrent(
    String text, {
    String? localeCode,
    bool Function()? valid,
    bool localOnly = false,
    bool liveScene = false,
  }) => _speak(text, localeCode: localeCode, valid: valid,
      localOnly: localOnly, liveScene: liveScene);

  // Demo audio goes through the same interruption & echo guard, but never
  // submits anything to a provider or silently synthesizes a replacement.
  Future<bool> playExample(String text, bool Function() valid) =>
      _speak(text, localeCode: 'ar', valid: valid, liveScene: true,
          localOnly: true, clipsOnly: true);

  Future<bool> _speak(
    String text, {
    String? localeCode,
    bool Function()? valid,
    bool localOnly = false,
    bool liveScene = false,
    bool clipsOnly = false,
  }) async {
    if (_muted || text.trim().isEmpty || valid?.call() == false) return false;
    final id = ++_stopGeneration;
    bool current() =>
        id == _stopGeneration && !_muted && valid?.call() != false;
    final replace = speaking.value;
    _lastOutput = text;
    audible.value = false;
    speaking.value = true;
    try {
      if (replace) await _silence();
      if (!current()) return false;
      final neural = _neural;
      neural?.playback = (playing) {
        if (id == _stopGeneration) audible.value = playing;
      };

      final arabic = _locale(localeCode).startsWith('ar');
      if (arabic && neural != null) {
        final path = liveScene ? SceneClips.asset(text) : null;
        if (path != null) {
          if (await neural.playAsset(path, current, scene: true)) {
            if (id != _stopGeneration) return false;
            _spokenUtterances++;
            return true;
          }
          if (!current()) return false;
        }
        for (final prompt in BaseerPrompt.values) {
          if (text != prompt.text) continue;
          if (await neural.playPrompt(prompt, current)) {
            _spokenUtterances++;
            return true;
          }
          if (!current()) return false;
          break;
        }
      }
      if (clipsOnly) return false;
      final useCloud = arabic && !localOnly && neural != null && neural.enabled;
      final chunks = EgyptianSpeechChunker.split(text, maxLength: liveScene && useCloud ? 110 : EgyptianSpeechChunker.maxChunkLength);
      var first = 0;
      if (useCloud) {
        neural.realtime = liveScene;
        try {
          if (!neural.hasProxy && neural.gateway != null) {
            await neural.gateway!.reconnect().timeout(const Duration(milliseconds: 1200), onTimeout: () => false);
            if (!current()) return false;
          }
          if (neural.available) first = await neural.play(chunks, current);
        } on Object {
          if (!current()) return false;
          // Continue through the same user-selected fallback as a failed request.
          await neural.stop();
        }
        if (id != _stopGeneration) return false;
        _spokenUtterances += first;
        if (first < chunks.length && !neural.allowDeviceFallback) {
          // Don't switch timbre halfway through a page. Avoid a loop of
          // spoken outage messages on the camera's periodic refresh.
          final now = DateTime.now();
          if (current() && (_lastWarning == null ||
              now.difference(_lastWarning!) > const Duration(seconds: 20))) {
            _lastWarning = now;
            _lastOutput = BaseerPrompt.unavailable.text;
            await neural.playPrompt(BaseerPrompt.unavailable, current);
          }
          return false;
        }
      }
      if (first >= chunks.length) return first > 0;
      if (!current()) return false;
      final locale = await useLanguage(localeCode).timeout(const Duration(seconds: 3));
      for (final chunk in chunks.skip(first)) {
        if (!current()) return false;
        AppLogger.instance.log('tts', 'speak[$locale] ($_spokenUtterances)');
        audible.value = true;
        var result = await _tts.speak(chunk).timeout(estimateSpeech(chunk));
        // Some engines advertise a voice but reject it when its data is
        // missing. Retry only an explicit rejection, never a timeout/stop.
        if ((result == 0 || result == false || result == -1) &&
            arabic && current()) {
          _arabicVoice = null;
          _activeLocale = '';
          for (final tag in {locale, 'ar-SA', 'ar-EG', 'ar'}) {
            if (!current()) return false;
            final accepted = await _tts.setLanguage(tag)
                .timeout(const Duration(milliseconds: 450));
            if (accepted == 1 || accepted == true) {
              _arabicLocale = tag;
              _activeLocale = tag;
              break;
            }
          }
          if (!current()) return false;
          result = await _tts.speak(chunk).timeout(estimateSpeech(chunk));
        }
        if (id != _stopGeneration ||
            (result != 1 && result != true && result != null))
          return false;
        _spokenUtterances++;
      }
      return true;
    } on Object catch (error) {
      if (id == _stopGeneration) {
        _lastError = error.runtimeType.toString();
        _engineReady = false;
        await _silence();
      }
      return false;
    } finally {
      if (id == _stopGeneration) {
        audible.value = false;
        speaking.value = false;
      }
    }
  }

  Future<void> _stopDevice() async {
    try {
      await _tts.stop().timeout(const Duration(milliseconds: 650));
    } on Object {
      /* no local engine */
    }
  }

  Future<void> _silence() async {
    await Future.wait([if (_neural != null) _neural.stop(), _stopDevice()]);
  }

  Future<void> stop() {
    ++_stopGeneration;
    audible.value = false;
    speaking.value = false;
    return _silence();
  }

  void setMuted(bool muted) {
    _muted = muted;
    if (muted) unawaited(stop());
  }

  Future<void> setRate(double rate) async {
    try {
      await _tts.setSpeechRate(rate);
    } on Object catch (e) {
      AppLogger.instance.log('tts', 'setSpeechRate($rate) failed: $e');
    }
  }

  /// Applies a voice change to the device engine immediately (no restart).
  ///
  /// Used by the Egyptian voice settings: the Azure player speaks most of the
  /// time, but the device engine is the fallback, and it must not keep the old
  /// voice after the user picked a new one.
  Future<void> setVoicePreference({
    required String localeId,
    Map<String, String>? voice,
    double? rate,
    double? pitchValue,
  }) async {
    if (!await init()) return;
    try {
      if (voice != null) await _tts.setVoice(voice);
      await _tts.setLanguage(localeId);
      _activeLocale = localeId;
      if (rate != null) await _tts.setSpeechRate(rate);
      if (pitchValue != null) await _tts.setPitch(pitchValue);
      AppLogger.instance.log(
        'tts',
        'voice preference applied → $localeId'
            '${voice?['name'] == null ? '' : ' (${voice!['name']})'}'
            '${rate == null ? '' : ' rate=$rate'}',
      );
    } on Object catch (e) {
      _lastError = '$e';
      AppLogger.instance.log('tts', 'setVoicePreference failed: $e');
    }
  }

  /// Maps an app language code to a BCP-47 locale understood by the platform TTS.
  String _locale(String? code) {
    // Every Arabic request resolves through the device's chosen dialect, so
    // "prefer Egyptian" is decided once (in the selector) instead of being
    // hard-coded per call site.
    final resolved = TtsVoiceSelector.normaliseRequest(
      code ?? _defaultLocale,
      _arabicLocale,
    );
    if (resolved.trim().isEmpty) return _defaultLocale;
    switch (resolved) {
      case 'ar':
        return _arabicLocale ?? 'ar-EG';
      case 'fr':
        return 'fr-FR';
      case 'es':
        return 'es-ES';
      case 'de':
        return 'de-DE';
      case 'it':
        return 'it-IT';
      case 'en':
        return 'en-US';
      case '':
        return _defaultLocale;
      default:
        return resolved.contains('-')
            ? resolved
            : '$resolved-${resolved.toUpperCase()}';
    }
  }

  static void heavyImpact() => HapticFeedback.heavyImpact();
  static void mediumImpact() => HapticFeedback.mediumImpact();
  static void lightImpact() => HapticFeedback.lightImpact();
  static void selection() => HapticFeedback.selectionClick();

  /// Short cue used when a long operation starts / finishes.
  static Future<void> cueStart() async {
    HapticFeedback.mediumImpact();
    await SystemSound.play(SystemSoundType.click);
  }

  static Future<void> cueEnd() async {
    HapticFeedback.lightImpact();
    await SystemSound.play(SystemSoundType.alert);
  }
}
