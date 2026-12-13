import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'app_logger.dart';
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
  TtsService();

  final FlutterTts _tts = FlutterTts();

  /// True while an utterance is sounding.
  ///
  /// The global voice controller watches this so it never acts on the app's own
  /// voice coming back through the speaker. Cleared from the engine's own
  /// completion/cancel/error callbacks — `speak()` returns when the utterance is
  /// *accepted*, not when it finishes — with a watchdog so a callback that never
  /// arrives cannot leave the app permanently deaf to everything but "توقف".
  final ValueNotifier<bool> speaking = ValueNotifier<bool>(false);

  Timer? _speakWatchdog;
  bool _engineReady = false;
  bool _bindAttempted = false;
  bool _muted = false;
  bool _stopping = false;
  String? _lastError;
  String _activeLocale = '';
  int _spokenUtterances = 0;

  /// Locale used when a caller does not name one. Live Assist sets this to
  /// Arabic as soon as the screen opens, so speech never depends on the device
  /// locale; other features keep the English default.
  String _defaultLocale = 'en-US';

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
      if (choice.voice != null) {
        // setVoice is the only way to choose between two voices of the same locale.
        await _tts.setVoice(choice.voice!);
      }
      await _tts.setLanguage(choice.localeId);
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
    if (_bindAttempted && !force) return _engineReady;
    _bindAttempted = true;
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
      await _tts.setVolume(1.0); // flutter_tts speaks on STREAM_MUSIC by default
      // Pick the dialect before the first utterance: an assistant that starts in the
      // wrong Arabic, or in English, has already failed the user it is for.
      await _selectArabicVoice(languages);
      await _tts.setSpeechRate(
        _arabicLocale == null ? defaultRate : arabicRate,
      );
      await _tts.setPitch(pitch);
      await _tts.awaitSpeakCompletion(true);
      // These handlers are void-returning setters in flutter_tts, not futures.
      _tts.setStartHandler(
        () => AppLogger.instance.log('tts', 'utterance started'),
      );
      _tts.setCompletionHandler(() {
        _speakWatchdog?.cancel();
        speaking.value = false;
        AppLogger.instance.log('tts', 'utterance completed');
      });
      _tts.setCancelHandler(() {
        _speakWatchdog?.cancel();
        speaking.value = false;
        AppLogger.instance.log('tts', 'utterance cancelled');
      });
      _tts.setErrorHandler((message) {
        _speakWatchdog?.cancel();
        speaking.value = false;
        _lastError = '$message';
        AppLogger.instance.log('tts', 'engine error: $message');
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
      if (available != true) {
        chosen = await _fallbackLocale(wanted);
        AppLogger.instance.log(
          'tts',
          'language $wanted not installed (available=$available) — using $chosen',
        );
      }
      await _tts.setLanguage(chosen);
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
      final locale = voice is Map ? (voice['locale'] ?? voice['language']) : null;
      if (locale is String && locale.isNotEmpty) return locale;
    } on Object catch (_) {
      // fall through to the requested tag; the engine will use its own default
    }
    return wanted;
  }

  /// Speaks [text], waiting for the utterance to finish. True when accepted.
  Future<bool> speak(String text, {String? localeCode}) async {
    if (_muted) {
      AppLogger.instance.log('tts', 'speak skipped (muted)');
      return false;
    }
    if (text.trim().isEmpty) return false;
    final locale = await useLanguage(localeCode);
    return _utter(text, locale);
  }

  /// Interrupts current speech and speaks [text] — for priority guidance.
  Future<bool> announce(String text, {String? localeCode}) async {
    if (_muted) {
      AppLogger.instance.log('tts', 'announce skipped (muted)');
      return false;
    }
    if (text.trim().isEmpty) return false;
    final locale = await useLanguage(localeCode);
    try {
      await _tts.stop();
    } on Object catch (_) {}
    return _utter(text, locale);
  }

  /// Speaking takes roughly one character per 60 ms at rate 0.5; the extra second
  /// is slack. Only used to release the flag if the engine never calls back.
  static Duration estimateSpeech(String text) =>
      Duration(milliseconds: 1000 + (text.length * 60).clamp(0, 120000));

  Future<bool> _utter(String text, String locale) async {
    final preview = text.length > 60 ? '${text.substring(0, 60)}…' : text;
    _stopping = false;
    speaking.value = true;
    _speakWatchdog?.cancel();
    _speakWatchdog = Timer(estimateSpeech(text), () {
      if (speaking.value) {
        AppLogger.instance.log('tts', 'speaking flag released by watchdog');
        speaking.value = false;
      }
    });
    AppLogger.instance.log(
      'tts',
      'speak[$locale] ($_spokenUtterances) "$preview"',
    );
    try {
      final result = await _tts.speak(text);
      _spokenUtterances++;
      // A null/false result means the engine declined the utterance (no voice
      // data, engine busy, audio focus refused).
      if (result != 1 && result != true && result != null) {
        // A stop() we asked for (ending the session, muting) cancels the
        // in-flight utterance and makes speak() report 0 — that is not a
        // rejection, and must not trigger the wrong-language fallback.
        if (_stopping) {
          AppLogger.instance.log('tts', 'utterance stopped on request (result=$result)');
          return false;
        }
        _lastError = 'speak rejected ($result)';
        AppLogger.instance.log('tts', 'speak rejected by engine: $result');
        // If the text cannot be spoken in the requested voice (wrong script for
        // the voice, or the engine busy), speak it with the device default voice
        // rather than leaving a blind user in silence.
        if (locale != 'en-US') {
          try {
            await _tts.setLanguage('en-US');
            final retry = await _tts.speak(text);
            _spokenUtterances++;
            AppLogger.instance.log(
              'tts',
              'speak retried in en-US after rejection (result=$retry)',
            );
            await _tts.setLanguage(locale);
            return retry == 1 || retry == true || retry == null;
          } on Object catch (fallbackError) {
            _lastError = '$fallbackError';
            AppLogger.instance.log('tts', 'en-US fallback failed: $fallbackError');
          }
        }
        return false;
      }
      return true;
    } on Object catch (e) {
      _lastError = '$e';
      AppLogger.instance.log('tts', 'speak failed: $e');
      // One retry after a forced rebind: engines get dropped (audio focus loss,
      // service restart) and a single retry recovers most of those.
      try {
        await init(force: true);
        await _tts.setLanguage(locale);
        await _tts.speak(text);
        _spokenUtterances++;
        AppLogger.instance.log('tts', 'speak recovered after rebind');
        return true;
      } on Object catch (retryError) {
        _lastError = '$retryError';
        AppLogger.instance.log('tts', 'speak retry failed: $retryError');
        return false;
      }
    }
  }

  Future<void> stop() async {
    _stopping = true;
    _speakWatchdog?.cancel();
    speaking.value = false;
    try {
      await _tts.stop();
    } on Object catch (_) {}
  }

  void setMuted(bool muted) {
    _muted = muted;
    AppLogger.instance.log('tts', 'muted=$muted');
    if (muted) {
      _speakWatchdog?.cancel();
      speaking.value = false;
      _tts.stop().catchError((Object _) => 0);
    }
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
    final resolved = TtsVoiceSelector.normaliseRequest(code ?? '', _arabicLocale);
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
