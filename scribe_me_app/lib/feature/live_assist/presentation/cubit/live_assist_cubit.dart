import 'dart:async';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/voice/live_assist_bridge.dart';

import '../../../../core/error/failures.dart';
import '../../../../core/models/media_models.dart';
import '../../../../core/models/system_models.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/barge_in_policy.dart';
import '../../../../core/services/chime_service.dart';
import '../../../../core/services/live_assist_engine.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/vision_service.dart';
import '../../../../core/services/frame_grabber.dart';
import '../../../../core/services/platform_bridge.dart';
import '../../../../core/services/speech_service.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../core/services/voice_intent.dart';
import '../../../../core/services/vibration_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../data/repositories/live_assist_repository.dart';

class LiveAssistState extends Equatable {
  const LiveAssistState({
    this.stage = LiveStage.idle,
    this.events = const [],
    this.beats = const [],
    this.elapsed = 0,
    this.micOn = true,
    this.screenSharing = false,
    this.glassesVideo = false,
    this.voices = const [],
    this.selectedVoiceId,
    this.recording,
    this.failure,
    this.degraded = false,
    this.notice,
    this.personality = 'default',
    this.speed = 'default',
    this.language = 'en',
    this.walkingMode = false,
    this.listening = false,
    this.narrationPaused = false,
  });

  final LiveStage stage;
  final List<LiveSessionEvent> events;
  final List<NarrationBeat> beats;
  final int elapsed;
  final bool micOn;
  final bool screenSharing;
  final bool glassesVideo;
  final List<VoiceModel> voices;
  final String? selectedVoiceId;
  final RecordingModel? recording;
  final Failure? failure;
  final bool degraded;

  /// Non-fatal status line (for example: running without the microphone, or with
  /// a simulated screen share because the OS refused the native service). Kept in
  /// state so a degraded session is visible instead of silently broken.
  final String? notice;

  final String personality;
  final String speed;
  final String language;

  /// Walking & Navigation Mode: hazard-only narration, faster sampling, and a
  /// gentle chime + haptic before each warning (see [toggleWalkingMode]).
  final bool walkingMode;

  /// True while the microphone is open so the user can cut in (barge-in).
  final bool listening;

  /// Automatic narration paused by voice ("توقف") or by the control; resumed with
  /// "كمل" / "استمر".
  final bool narrationPaused;

  LiveAssistState copyWith({
    LiveStage? stage,
    List<LiveSessionEvent>? events,
    List<NarrationBeat>? beats,
    int? elapsed,
    bool? micOn,
    bool? screenSharing,
    bool? glassesVideo,
    List<VoiceModel>? voices,
    String? selectedVoiceId,
    RecordingModel? recording,
    Failure? failure,
    bool? degraded,
    String? notice,
    String? personality,
    String? speed,
    String? language,
    bool? walkingMode,
    bool? listening,
    bool? narrationPaused,
    bool clearFailure = false,
    bool clearNotice = false,
    bool clearRecording = false,
  }) =>
      LiveAssistState(
        stage: stage ?? this.stage,
        events: events ?? this.events,
        beats: beats ?? this.beats,
        elapsed: elapsed ?? this.elapsed,
        micOn: micOn ?? this.micOn,
        screenSharing: screenSharing ?? this.screenSharing,
        glassesVideo: glassesVideo ?? this.glassesVideo,
        voices: voices ?? this.voices,
        selectedVoiceId: selectedVoiceId ?? this.selectedVoiceId,
        recording: clearRecording ? null : (recording ?? this.recording),
        failure: clearFailure ? null : (failure ?? this.failure),
        degraded: degraded ?? this.degraded,
        notice: clearNotice ? null : (notice ?? this.notice),
        personality: personality ?? this.personality,
        speed: speed ?? this.speed,
        language: language ?? this.language,
        walkingMode: walkingMode ?? this.walkingMode,
        listening: listening ?? this.listening,
        narrationPaused: narrationPaused ?? this.narrationPaused,
      );

  String get elapsedLabel {
    final m = (elapsed ~/ 60).toString().padLeft(2, '0');
    final s = (elapsed % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  bool get isLive => stage == LiveStage.live;

  @override
  List<Object?> get props => [
        stage,
        elapsed,
        micOn,
        screenSharing,
        glassesVideo,
        recording,
        degraded,
        notice,
        failure,
        selectedVoiceId,
        personality,
        speed,
        language,
        // Must be listed, or `emit` treats the new state as unchanged (Equatable)
        // and both the toggle UI and the walking flag silently never update.
        walkingMode,
        listening,
        narrationPaused,
        beats.length,
        events.length,
      ];
}

enum LiveStage { idle, preparing, live, ending, ended, failed }

/// Drives a Live Assist session: token handshake → engine connect → mic/screen/
/// glasses toggles → narration beats → recording hand-off → quota accounting.
///
/// The transport is an [LiveAssistEngine]; the app ships the local simulation and
/// swaps in a realtime SFU engine without touching this cubit.
class LiveAssistCubit extends Cubit<LiveAssistState> {
  LiveAssistCubit(
    this._repo,
    this._prefs,
    this._bridge,
    this._tts,
    this._permissions,
    this._vision,
    this._frames,
    this._chime,
    this._stt,
    this._vibration,
  ) : super(const LiveAssistState()) {
    _loadPreferences();
  }

  final LiveAssistRepository _repo;
  final PrefsService _prefs;
  final PlatformBridge _bridge;
  final TtsService _tts;
  final PermissionService _permissions;
  final VisionService _vision;
  final FrameGrabber _frames;
  final ChimeService _chime;

  /// Live speech recognition. Separate from [LiveAssistCubit._speech] (the
  /// utterance queue) — this is the microphone.
  final SpeechService _stt;

  /// Hazard and confirmation vibration: native `Vibrator` first, touch-feedback
  /// haptics only when the platform has none.
  final VibrationService _vibration;

  /// Serialises utterances so consecutive narration beats queue instead of
  /// replacing each other (`TtsService.speak` awaits utterance completion).
  Future<void> _speech = Future<void>.value();

  /// Queues a spoken line on the narration chain.
  ///
  /// Status prompts used to fire outside the chain, so a prompt arriving while a
  /// description was being spoken collided with it and the engine rejected the
  /// utterance (`speak rejected by engine: 0`). Everything spoken now shares one
  /// queue.
  /// Test seam: queues a narration line exactly as the analyser would.
  @visibleForTesting
  void say(String text, {String? locale}) => _say(text, locale: locale);

  void _say(String text, {String? locale, bool priority = false}) {
    final code = locale ?? _voiceLocale;
    final generation = _speechGeneration;
    _speech = _speech.then((_) async {
      // A barge-in or a stop command happened while this line sat in the queue:
      // drop it rather than talk over the user.
      if (generation != _speechGeneration) {
        AppLogger.instance.log('live', 'queued utterance dropped (superseded)');
        return;
      }
      _markSpeaking(true);
      try {
        // Priority lines (a hazard, an OCR answer) use `announce`, which ducks
        // rather than queues behind whatever is already playing.
        if (priority) {
          await _tts.announce(text, localeCode: code);
        } else {
          await _tts.speak(text, localeCode: code);
        }
      } finally {
        _markSpeaking(false);
      }
    }).catchError(
      (Object e) {
        AppLogger.instance.log('live', 'speech chain error: $e');
      },
    );
  }

  /// How many gentle chimes a severity earns: silence for a clear path, one for
  /// something approaching, two quick ones for a hazard that is nearly on top of
  /// the user. Pure + public so the alert policy is unit-tested.
  @visibleForTesting
  static int chimeCountFor(ProximityLevel level) => switch (level) {
        ProximityLevel.close => 2,
        ProximityLevel.near => 1,
        ProximityLevel.none => 0,
      };

  /// Chime + speech order on the narration chain: the tone must land *before*
  /// the warning sentence, and never in the middle of the previous one.
  ///
  /// Vibration fires immediately rather than on the queue — a tactile alert that
  /// waits behind a sentence is useless to someone about to walk into a door.
  void _sayWithAlert(String text, ProximityLevel level) {
    if (level != ProximityLevel.none) {
      unawaited(_vibration.hazard(level));
    }
    final times = chimeCountFor(level);
    if (times == 0) {
      _say(text);
      return;
    }
    final generation = _speechGeneration;
    _speech = _speech
        .then((_) async {
          if (generation != _speechGeneration) {
            AppLogger.instance.log('live', 'queued alert dropped (superseded)');
            return false;
          }
          _markSpeaking(true);
          try {
            await _chime.play(times: times);
            return await _tts.speak(text, localeCode: _voiceLocale);
          } finally {
            _markSpeaking(false);
          }
        })
        .catchError((Object e) {
          AppLogger.instance.log('live', 'alert chain error: $e');
          return false;
        });
  }

  // ------------------------------------------------- keep quiet on genuine barge-in
  /// Invalidates every queued utterance and stops the engine mid-sentence.
  ///
  /// A generation counter rather than a queue flush: `_speech` is an append-only
  /// future chain, so queued lines still run — they just find themselves stale and
  /// return without speaking.
  int _speechGeneration = 0;
  bool _speaking = false;
  DateTime? _speechStartedAt;

  bool get isSpeaking => _speaking;
  int get bargeInCount => _stt.interruptionCount;

  void _markSpeaking(bool value) {
    _speaking = value;
    _speechStartedAt = value ? DateTime.now() : null;
  }

  /// Barge-in / "توقف" entry point: cut the voice off now, not after the sentence.
  Future<void> cancelSpeech({String reason = 'user request'}) async {
    _speechGeneration++;
    // Also invalidate in-flight vision: a description already on the wire would
    // otherwise land after the stop and be spoken anyway, which is exactly the
    // "locked into finishing the cycle" the user reported.
    _visionGeneration++;
    _markSpeaking(false);
    try {
      await _tts.stop();
    } on Object catch (e) {
      AppLogger.instance.log('live', 'tts stop failed: $e');
    }
    AppLogger.instance.log('live', 'speech cancelled ($reason)');
  }

  /// Incremented by every stop/pause: a vision round-trip captures it before the
  /// network await and abandons its result if it changed. The Dio request itself
  /// cannot always be aborted mid-flight, but a stale answer is never spoken or
  /// queued, which is what the user actually experiences.
  int _visionGeneration = 0;

  // ------------------------------------------------------------- microphone
  /// Opens the microphone so the user can talk over the assistant at any moment.
  ///
  /// [announce] is true only for the explicit control: a missing recogniser must
  /// not nag at every session start, but a user who taps "listen" deserves to know.
  /// True while the app-wide recogniser owns the microphone.
  ///
  /// Guarded: the cubit is constructed directly in unit tests, where no bridge is
  /// registered — a missing bridge must mean "open my own recogniser", never a crash.
  bool _globalMicOwns() {
    try {
      return getIt<LiveAssistBridge>().globalMicOwns?.call() ?? false;
    } on Object catch (_) {
      return false;
    }
  }

  /// True when the Live Assist tab is the visible one. Defaults to true when the
  /// bridge is absent (unit tests construct the cubit directly).
  bool _tabVisible() {
    try {
      return getIt<LiveAssistBridge>().tabVisible?.call() ?? true;
    } on Object catch (_) {
      return true;
    }
  }

  /// Go Live keeps the microphone in a tighter pause window than the global
  /// dictation default (6 s): during a session the user speaks in short commands
  /// ("توقف", "اشرح") and a 6 s pause means a command can land inside a dead
  /// window and be lost.
  static const Duration _livePauseFor = Duration(seconds: 3);

  Future<void> _startListening({bool announce = false}) async {
    if (_stt.isListening) return;
    // One recogniser for the whole app. Opening a second here is what left Go Live
    // silent until a session started, and what made one phrase arrive twice.
    if (_globalMicOwns()) {
      AppLogger.instance.log('live', 'listening via the app-wide microphone');
      if (!isClosed) emit(state.copyWith(listening: true));
      return;
    }
    _stt
      ..onResult = _onSpeechResult
      ..onSpeechDetected = () {}; // sound level changes are far too noisy to gate on
    final ready = await _stt.init();
    if (!ready) {
      AppLogger.instance.log('stt', 'no recogniser — barge-in unavailable');
      if (announce && !isClosed) emit(state.copyWith(notice: 'live_assist_stt_unavailable'));
      return;
    }
    await _stt.listen(pauseFor: _livePauseFor);
    if (!isClosed) emit(state.copyWith(listening: _stt.isListening));
  }

  /// TalkBack-friendly control: the user can also open/close the mic by tapping.
  Future<void> toggleListening() async {
    // With the app-wide microphone in charge, the in-session control drives *that*
    // one rather than a recogniser of its own.
    if (_globalMicOwns()) {
      try {
        final toggle = getIt<LiveAssistBridge>().toggleGlobalListening;
        if (toggle != null) {
          final listening = await toggle();
          if (!isClosed) emit(state.copyWith(listening: listening));
          _say(_spoken(listening ? 'listening_on' : 'listening_off', _voiceLocale));
          return;
        }
      } on Object catch (e) {
        AppLogger.instance.log('live', 'global mic toggle failed: $e');
      }
    }
    if (state.listening) {
      await _stt.stop();
      if (!isClosed) emit(state.copyWith(listening: false));
      _say(_spoken('listening_off', _voiceLocale));
      return;
    }
    await _startListening(announce: true);
    _say(_spoken('listening_on', _voiceLocale));
  }

  /// Every recognised phrase lands here — partials drive barge-in, finals become
  /// commands or questions.
  void _onSpeechResult(String text, bool isFinal) {
    AppLogger.instance.log('stt', '${isFinal ? 'final' : 'partial'}: "$text"');
    final sinceStart =
        _speechStartedAt == null ? null : DateTime.now().difference(_speechStartedAt!);
    // A stop word is honoured on a PARTIAL too, exactly like the app-wide
    // recogniser does: waiting for the final result means several more seconds of
    // speech the user already asked to stop.
    if (VoiceIntentParser.isUrgentStop(text)) {
      _stt.noteInterruption();
      unawaited(pauseNarration());
      return;
    }
    if (BargeInPolicy.shouldInterrupt(
      transcript: text,
      speaking: _speaking,
      sinceSpeechStart: sinceStart,
    )) {
      _stt.noteInterruption();
      unawaited(cancelSpeech(reason: 'barge-in "$text"'));
    }
    // Only finals are acted on as a command: partials are the barge-in signal.
    if (isFinal) unawaited(submitSpokenQuery(text));
  }

  /// Routes one spoken phrase: stop / resume / read / explain / free-form question.
  ///
  /// A compound utterance ("خلاص وقف، اشرح الجزء ده") is not reduced to its first
  /// half: a stop phrase stops the current cycle, and an explanation phrase in the
  /// same breath then explains the current moment instead of being discarded.
  ///
  /// Public and side-effect-light so the whole conversation policy is testable
  /// without a microphone.
  Future<void> submitSpokenQuery(String transcript) async {
    final intent = VoiceIntentParser.classify(transcript);
    final compound = intent == VoiceIntent.stop &&
        VoiceIntentParser.wantsExplanation(transcript);
    AppLogger.instance.log(
      'live',
      'spoken intent=${intent.name}${compound ? ' + explain' : ''}: "$transcript"',
    );
    if (compound) {
      await pauseNarration();
      return explainCurrentFrame();
    }
    switch (intent) {
      case VoiceIntent.stop:
        return pauseNarration();
      case VoiceIntent.resume:
        return resumeNarration();
      case VoiceIntent.readText:
        return readCurrentFrame();
      case VoiceIntent.explain:
        return explainCurrentFrame();
      case VoiceIntent.question:
        return answerQuestion(transcript);
    }
  }

  /// "توقف" / "اسكت": silence now, stop scanning, keep the session (and the mic)
  /// alive for "كمل".
  Future<void> pauseNarration() async {
    if (state.narrationPaused) return;
    // Bump before emitting so an in-flight analysis sees the change the moment
    // its await returns.
    _visionGeneration++;
    emit(state.copyWith(narrationPaused: true));
    await cancelSpeech(reason: 'pause command');
    _visionTimer?.cancel();
    _visionTimer = null;
    AppLogger.instance.log('live', 'narration paused (voice or control)');
    // Spoken *after* the cut, so the user hears a short acknowledgement, not
    // another paragraph.
    _say(_spoken('narration_paused', _voiceLocale));
  }

  Future<void> resumeNarration() async {
    if (!state.narrationPaused) {
      _say(_spoken('narration_running', _voiceLocale));
      return;
    }
    emit(state.copyWith(narrationPaused: false));
    _lastWalkingLine = null;
    _lastSpokenLine = null;
    if (state.stage == LiveStage.live) _startVisionLoop();
    AppLogger.instance.log('live', 'narration resumed (voice or control)');
    _say(_spoken('narration_resumed', _voiceLocale));
  }

  Future<void> toggleNarrationPaused() =>
      state.narrationPaused ? resumeNarration() : pauseNarration();

  /// Starts the session if it is not running yet, so a spoken vision command works
  /// on the first try.
  ///
  /// "اقرأ" inside Go Live before pressing play used to do nothing whatsoever: the
  /// phrase was understood and then dropped by a stage guard, with no camera and no
  /// explanation. The user asked to read — so the camera starts itself.
  Future<bool> _ensureLiveForVision({String? reason}) async {
    if (state.stage == LiveStage.live) return true;
    if (state.stage == LiveStage.preparing || state.stage == LiveStage.ending) {
      AppLogger.instance.log('live', 'vision command during ${state.stage.name}: ignored');
      return false;
    }
    AppLogger.instance.log(
      'live',
      'vision command${reason == null ? '' : ' "$reason"'} — starting the camera',
    );
    await startSession();
    return state.stage == LiveStage.live;
  }

  /// Answers the user's own question from the current camera frame — no canned
  /// script, the model sees what the user sees and answers what was asked.
  Future<void> answerQuestion(String question) async {
    if (question.trim().isEmpty) return;
    if (!await _ensureLiveForVision(reason: question)) {
      if (!isClosed) _say(_spoken('vision_unavailable', _voiceLocale));
      return;
    }
    if (isClosed) return;
    final generation = _visionGeneration;
    final jpeg = await _frames.grab();
    if (_stale(generation)) return;
    if (jpeg == null || jpeg.isEmpty) {
      AppLogger.instance.log('vision', 'question without a frame: "$question"');
      emit(state.copyWith(notice: 'live_assist_vision_nothing'));
      _say(_spoken('vision_unavailable', _voiceLocale));
      return;
    }
    final description = await _vision.ask(
      jpeg,
      question: question,
      arabic: _voiceLocale.startsWith('ar'),
    );
    if (_stale(generation)) return;
    await _speakResult(description, tag: 'ask');
  }

  /// "اشرح" / "اشرحلي" / "وضح" / "فسر" / "explain": a fuller read of the current
  /// moment than the automatic narration gives, on demand.
  ///
  /// Works whether or not narration is paused: asking to explain one moment must
  /// not silently restart the continuous loop, and it must not require the loop to
  /// be running either. Unlike the continuous loop it always grabs a fresh frame,
  /// so the answer is about what is in front of the user *now*.
  ///
  /// From another tab (the tab is mounted but not visible) it only answers if the
  /// camera is already live: switching the camera on behind the user's back as a
  /// side effect of a voice phrase would be worse than saying it is not available.
  Future<void> explainCurrentFrame() async {
    final visible = _tabVisible();
    if (!visible && state.stage != LiveStage.live) {
      AppLogger.instance.log('live', 'explain ignored: camera not live and tab not visible');
      _say(_spoken('vision_unavailable', _voiceLocale));
      return;
    }
    if (!await _ensureLiveForVision(reason: 'explain')) {
      if (!isClosed) _say(_spoken('vision_unavailable', _voiceLocale));
      return;
    }
    if (isClosed) return;
    final generation = _visionGeneration;
    final jpeg = await _frames.grab();
    if (_stale(generation)) return;
    if (jpeg == null || jpeg.isEmpty) {
      emit(state.copyWith(notice: 'live_assist_vision_nothing'));
      _say(_spoken('vision_unavailable', _voiceLocale));
      return;
    }
    final description = await _vision.explain(
      jpeg,
      arabic: _voiceLocale.startsWith('ar'),
    );
    if (_stale(generation)) return;
    await _speakResult(description, tag: 'explain');
  }

  /// True when a stop/pause happened (or the cubit closed) while an answer was in
  /// flight: the result is stale and must not be spoken.
  bool _stale(int generation) {
    if (isClosed) return true;
    if (generation != _visionGeneration) {
      AppLogger.instance.log('vision', 'in-flight answer dropped (stopped by the user)');
      return true;
    }
    return false;
  }

  /// "اقرأ النص": high-res frame → OCR → spoken, with the raw text kept on screen.
  Future<void> readCurrentFrame() async {
    if (!await _ensureLiveForVision(reason: 'read')) {
      if (!isClosed) _say(_spoken('vision_unavailable', _voiceLocale));
      return;
    }
    if (isClosed) return;
    final generation = _visionGeneration;
    final jpeg = await _frames.grab();
    if (_stale(generation)) return;
    if (jpeg == null || jpeg.isEmpty) {
      emit(state.copyWith(notice: 'live_assist_vision_nothing'));
      _say(_spoken('vision_unavailable', _voiceLocale));
      return;
    }
    final description = await _vision.readText(jpeg);
    if (_stale(generation)) return;
    await _speakResult(description, tag: 'ocr');
  }

  /// Speaks a vision result, or says out loud that it could not be produced —
  /// a silent failure is indistinguishable from a broken feature.
  Future<void> _speakResult(VisionDescription description, {required String tag}) async {
    if (description.hasText) {
      emit(state.copyWith(
        beats: [
          ...state.beats,
          NarrationBeat(
            text: description.text!,
            elapsedSeconds: state.elapsed,
            source: tag,
            priority: tag == 'ocr',
          ),
        ],
        clearNotice: true,
      ));
      await cancelSpeech(reason: 'new $tag answer');
      _say(description.text!);
      return;
    }
    AppLogger.instance.log(
      'vision',
      '$tag produced nothing (${description.note ?? description.source.name})',
    );
    emit(state.copyWith(notice: 'live_assist_vision_nothing'));
    _say(_spoken('vision_unavailable', _voiceLocale));
  }

  /// Locale narration should use: the selected voice's language when the user
  /// picked a voice (Omar / Noor are Arabic), else the app language.
  String get _voiceLocale {
    for (final voice in state.voices) {
      if (voice.id == state.selectedVoiceId) return voice.language;
    }
    return state.language;
  }

  /// Spoken strings resolved from an in-Dart table rather than the UI bundle:
  /// the spoken language follows the selected *voice* (which can differ from the
  /// UI locale), and easy_localization's `tr()` has no per-call locale here.
  static const Map<String, Map<String, String>> _spokenL10n = {
    'en': {
      'voice_preview':
          'Hi, this is your assistant. I will describe what is around you as we go.',
      'started': 'Live Assist is running. I will describe what is in front of you.',
      'mic_unavailable': 'Microphone permission not granted. Running in simulation.',
      'mic_on': 'Microphone live.',
      'mic_off': 'Microphone muted.',
      'ended': 'Live Assist session ended.',
      'language_set': 'English voice enabled.',
      'vision_unavailable':
          'I could not analyse the picture just now. I will try again.',
      'walking_on': 'Walking and navigation mode is on.',
      'walking_off': 'Walking mode is off.',
      'listening_on': 'Microphone open. Talk to me any time.',
      'listening_off': 'Microphone closed.',
      'narration_paused': 'Stopped. Say continue when you want me to resume.',
      'narration_resumed': 'Continuing.',
      'narration_running': 'Narration is already running.',
    },
    // Egyptian colloquial, not MSA: this is read aloud by an Egyptian voice to a
    // user who talks in this register, and formal Arabic here sounds like a
    // different, colder assistant.
    'ar': {
      'voice_preview': 'أهلاً، أنا مساعدك. هقولك اللي حواليك وانت ماشي.',
      'started': 'تمام، المساعد شغال. هقولك اللي قدامك على طول.',
      'mic_unavailable': 'مش مسموح للميكروفون. هشتغل معاك بالسيموليشن دلوقتي.',
      'mic_on': 'الميكروفون شغال.',
      'mic_off': 'قفلت الميكروفون.',
      'ended': 'خلصت الجلسة. لو احتاجتني قوللي.',
      'language_set': 'شغلتلك الصوت العربي.',
      'vision_unavailable': 'مش عارف أقرا الصورة دلوقتي. هجرب تاني.',
      'walking_on': 'شغلتلك وضع المشي، خلي بالك وأنا معاك',
      'walking_off': 'وقفت وضع المشي',
      'listening_on': 'الميكروفون مفتوح، اتكلم معايا وقت ما تحب.',
      'listening_off': 'قفلت الميكروفون.',
      'narration_paused': 'وقفت. قول كمل لما تحب أكمل.',
      'narration_resumed': 'ماشي، كملت.',
      'narration_running': 'أنا بكمل بالفعل.',
    },
  };

  String _spoken(String key, String language) {
    final lang = language.contains('-') ? language.split('-').first : language;
    return _spokenL10n[lang]?[key] ?? _spokenL10n['en']?[key] ?? key;
  }

  LiveAssistEngine? _engine;
  StreamSubscription<LiveSessionEvent>? _eventSub;
  StreamSubscription<NarrationBeat>? _beatSub;
  Timer? _ticker;

  /// Scene-analysis loop: every tick grabs a frame, asks the vision service what
  /// is in it, and speaks the answer. This is what replaced the canned script.
  Timer? _visionTimer;
  int _visionMisses = 0;
  bool _visionBusy = false;
  String? _sessionId;

  /// Last Walking Mode line + when it was spoken, so a persistent hazard is
  /// re-announced on a slower cadence instead of every frame.
  String? _lastWalkingLine;
  DateTime? _lastWalkingAt;

  /// Last automatic narration line, so an unchanged scene is not re-spoken every
  /// tick (repeat suppression in normal mode; Walking Mode has its own).
  String? _lastSpokenLine;

  /// Walking & Navigation Mode: hazard-focused narration, tighter sampling, and a
  /// gentle chime + haptic before every warning.
  ///
  /// Confirmed out loud, because the whole point is that the user is not looking
  /// at the screen. The mode is deliberately not persisted: it starts off each
  /// launch, so narration never silently switches to hazard-only rules.
  Future<void> toggleWalkingMode() async {
    final next = !state.walkingMode;
    emit(state.copyWith(walkingMode: next));
    _lastWalkingLine = null;
    _lastWalkingAt = null;
    _lastSpokenLine = null;
    if (next) {
      // Warm the tone generator now so the first hazard does not wait on it.
      unawaited(_chime.init());
      // Tactile confirmation that hazard alerts are live — the user cannot see the
      // toggle flip, and the double pulse is quicker to notice than the sentence.
      unawaited(_vibration.confirmWalkingMode());
    }
    AppLogger.instance.log(
      'live',
      'walking mode ${next ? 'ON' : 'OFF'} (interval '
          '${(next ? _walkingInterval : _normalInterval).inMilliseconds} ms)',
    );
    if (state.stage == LiveStage.live) _startVisionLoop();
    _say(next ? _spoken('walking_on', _voiceLocale) : _spoken('walking_off', _voiceLocale));
  }

  void _loadPreferences() {
    // Live Assist is a spoken assistant for blind users, so it opens in Arabic
    // regardless of the device locale, and the TTS default follows it. An
    // English-locale phone used to yield English narration for an Arabic user.
    _tts.setDefaultLocale(_prefs.narrationLanguage);
    emit(state.copyWith(
      personality: _prefs.aiPersonality,
      speed: _prefs.responseSpeed,
      language: _prefs.narrationLanguage,
      selectedVoiceId: _prefs.voiceId,
    ));
  }

  Future<void> loadVoices() async {
    final result = await _repo.voices();
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (voices) => emit(state.copyWith(
            voices: voices,
            // Default to an Arabic voice: `firstOrNull` used to pick Aria (en),
            // which silently pushed the whole narration into English.
            selectedVoiceId: state.selectedVoiceId ??
                voices
                    .firstWhere(
                      (voice) => voice.language.startsWith('ar'),
                      orElse: () => voices.first,
                    )
                    .id,
          )),
    );
  }

  Future<void> selectVoice(String voiceId) async {
    emit(state.copyWith(selectedVoiceId: voiceId));
    await _prefs.setVoiceId(voiceId);
    // Preview with the picked voice's own language: choosing Omar or Noor has to
    // produce Arabic speech, not Arabic text read out by an English voice.
    final locale = _voiceLocale;
    AppLogger.instance.log('live', 'voice=$voiceId locale=$locale');
    await _prefs.setNarrationLanguage(locale);
    _tts.setDefaultLocale(locale);
    final result = await _repo.onboardingSpeech(voiceId);
    result.fold(
      (_) => _tts.speak(
        'live_assist_voice_preview'.replaceAll('_', ' '),
        localeCode: locale,
      ),
      (_) => _tts.speak(
        _spoken('voice_preview', locale),
        localeCode: locale,
      ),
    );
  }

  Future<void> setPersonality(String personality) async {
    emit(state.copyWith(personality: personality));
    await _prefs.setAiPersonality(personality);
  }

  Future<void> setSpeed(String speed) async {
    emit(state.copyWith(speed: speed));
    await _prefs.setResponseSpeed(speed);
  }

  Future<void> setLanguage(String language) async {
    emit(state.copyWith(language: language));
    await _prefs.setAppLanguage(language);
    // The spoken language follows the picker too, so the choice sticks.
    await _prefs.setNarrationLanguage(language);
    _tts.setDefaultLocale(language);
    // Say something in the newly selected language: the quickest on-device proof
    // that the Arabic voice is actually bound. A silent assistant is a broken
    // assistant for a blind user, so this is spoken with the matching locale.
    _say(_spoken('language_set', language), locale: language);
  }

  /// Starts a session: permission floor → token → engine connect → mic publish.
  ///
  /// Anything that can be absent on a real device (microphone permission, the
  /// native keep-alive services, screen-capture consent) degrades to the local
  /// simulation with a [LiveAssistState.notice] instead of aborting the session,
  /// and any unexpected throw is converted into a failure state so the button can
  /// never leave the UI stuck on "connecting".
  Future<void> startSession({bool screenShare = false}) async {
    if (state.stage == LiveStage.live || state.stage == LiveStage.preparing) return;
    emit(state.copyWith(
      stage: LiveStage.preparing,
      clearFailure: true,
      clearNotice: true,
      beats: const [],
      events: const [],
    ));

    try {
      // 1. Permission floor. Ask before touching any native service that needs it:
      //    a `microphone` foreground service started without RECORD_AUDIO is
      //    rejected by Android 14+ and would otherwise take the process down.
      final micGranted = await _permissions.ensureMicrophone();
      if (!micGranted) {
        AppLogger.instance.log('live', 'microphone permission denied — keeping UI usable');
        emit(state.copyWith(notice: 'live_assist_microphone_unavailable'));
      }
      await _permissions.ensureNotifications();

      // 2. Session token handshake.
      _sessionId = 'session_${DateTime.now().millisecondsSinceEpoch}';
      final result = await _repo.token(sessionId: _sessionId!, screenShare: screenShare);
      if (result.isLeft()) {
        result.fold(
          (failure) => emit(state.copyWith(stage: LiveStage.failed, failure: failure)),
          (_) {},
        );
        return;
      }
      final credentials = result.getOrElse(
        () => const LiveKitCredentials(token: '', url: '', roomName: ''),
      );

      // 3. Native keep-alives are best-effort: the simulated engine never depends
      //    on them, so a refusal must not stop the session.
      if (micGranted) {
        final audioService = await _bridge.startAudioRecordingService();
        if (!audioService) {
          final reason = await _bridge.audioServiceLastError();
          AppLogger.instance.log('live', 'mic foreground service unavailable ($reason)');
        }
      }
      await _bridge.enableAec();
      await _bridge.enableNoiseSuppressor();

      // 4. Transport (local simulation by default, SFU engine when wired).
      final engine = SimulatedLiveAssistEngine(
        _tts,
        personality: state.personality,
        speed: state.speed,
        language: _voiceLocale,
      );
      _engine = engine;

      _eventSub = engine.events.listen(_onEvent);
      _beatSub = engine.beats.listen((beat) {
        if (isClosed) return;
        // Once the camera is feeding frames the canned scene script is dead
        // weight: the narration comes from the frames the user is actually
        // pointing at (see _analyseFrame).
        if (beat.source == 'scene' && _frames.isAttached) {
          AppLogger.instance.log('live', 'scripted beat skipped (live vision active)');
          return;
        }
        final beats = [...state.beats, beat];
        emit(state.copyWith(beats: beats));
        // Speech is the primary output for this feature: every narration beat is
        // spoken, not just the priority ones (a blind user cannot read the feed).
        //
        // Through `_say`, not the TTS directly: `_say` sets the speaking flag, and
        // without it BargeInPolicy never sees the assistant as talking, so a user
        // could not interrupt a scripted narration line at all.
        _say(beat.text, priority: beat.priority);
      });

      await engine.connect(
        roomName: credentials.roomName,
        token: credentials.token,
        url: credentials.url,
      );
      await engine.startMicrophone();

      if (screenShare) {
        await _startScreenShareInternal();
      }

      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) emit(state.copyWith(elapsed: state.elapsed + 1));
      });

      _startVisionLoop();

      // Barge-in plumbing: echo cancellation so the mic does not hear the
      // assistant's own voice, then open the microphone. Both are best-effort —
      // a session without barge-in still narrates.
      unawaited(_bridge.enableAec());
      unawaited(_bridge.enableNoiseSuppressor());
      unawaited(_startListening());

      emit(state.copyWith(stage: LiveStage.live, micOn: micGranted));
      // Speak the state change: for a blind user the spoken channel *is* the UI.
      _say(
        micGranted
            ? _spoken('started', _voiceLocale)
            : _spoken('mic_unavailable', _voiceLocale),
      );
      AppLogger.instance.log(
        'live',
        'session started ($_sessionId) mic=${micGranted ? 'on' : 'simulated'} '
            'room=${credentials.roomName.isEmpty ? 'local' : credentials.roomName}',
      );
    } on Object catch (error, stack) {
      AppLogger.instance.error('live', error, stack);
      await _teardown();
      emit(state.copyWith(
        stage: LiveStage.failed,
        failure: const ServerFailure('Live Assist could not start'),
      ));
    }
  }

  /// Runs the camera's frames through vision analysis while the session is live.
  ///
  /// Cadence is deliberately slow (~2.8 s): `takePicture()` is a full capture, and
  /// a blind user needs time to hear each sentence before the next one starts.
  /// Walking Mode tightens it to ~1.8 s so a hazard is caught before the next
  /// step; the overlap guard still prevents a slow round-trip from piling up.
  static const Duration _normalInterval = Duration(milliseconds: 2800);
  static const Duration _walkingInterval = Duration(milliseconds: 1800);

  /// A persistent hazard is re-announced on this cadence — repeating a warning
  /// every frame would drown out the next real one.
  static const Duration _walkingRepeat = Duration(seconds: 6);

  /// How long the cloud description may take before the instant on-device
  /// line is spoken instead of silence. 900 ms is past the point where a
  /// blind user starts wondering whether the assistant froze, and well
  /// before the cloud models (3–14 s) usually answer.
  static const Duration _fastInterimDelay = Duration(milliseconds: 900);

  Duration get _visionInterval =>
      state.walkingMode ? _walkingInterval : _normalInterval;

  void _startVisionLoop() {
    _visionTimer?.cancel();
    _visionMisses = 0;
    // First look quickly (the user just went live and expects feedback), then
    // settle into the steady cadence. Walking Mode looks sooner — the user may
    // already be moving.
    unawaited(Future<void>.delayed(
      state.walkingMode ? const Duration(milliseconds: 600) : const Duration(milliseconds: 1200),
      _analyseFrame,
    ));
    _visionTimer = Timer.periodic(
      _visionInterval,
      (_) => unawaited(_analyseFrame()),
    );
  }

  /// Walking Mode is hazard-only: a clear-path line is spoken once and then stays
  /// silent until the scene actually changes, and a hazard that persists is
  /// repeated only every [_walkingRepeat]. Without this the user hears "the path
  /// is clear" (or the same warning) every 1.8 s, which buries the real hazards.
  bool _shouldAnnounceWalking(String text, ProximityLevel proximity) {
    final changed = text != _lastWalkingLine;
    final due = _lastWalkingAt == null ||
        DateTime.now().difference(_lastWalkingAt!) >= _walkingRepeat;
    final hazard = proximity != ProximityLevel.none;
    final announce = changed || (hazard && due);
    if (announce) {
      _lastWalkingLine = text;
      _lastWalkingAt = DateTime.now();
    } else {
      AppLogger.instance.log(
        'vision',
        'walking: repeat suppressed (${proximity.name}) $text',
      );
    }
    return announce;
  }

  /// Speaks the instant on-device line for [jpeg] while the cloud description
  /// is still in flight (see [_fastInterimDelay]). Silent whenever the fast
  /// line has nothing to say: a label-less frame stays quiet rather than
  /// inventing content, and the cloud answer that follows is deduplicated
  /// against [_lastSpokenLine] like any other beat.
  Future<void> _speakFastInterim(
    Uint8List jpeg, {
    required bool arabic,
    required int generation,
  }) async {
    if (_stale(generation) || state.stage != LiveStage.live || state.narrationPaused) {
      return;
    }
    final VisionDescription fast;
    try {
      fast = await _vision.describeOnDeviceFast(jpeg, arabic: arabic);
    } on Object catch (e) {
      AppLogger.instance.log('vision', 'fast interim unavailable: $e');
      return;
    }
    if (!fast.hasText || _stale(generation) || state.stage != LiveStage.live) return;
    // Walking Mode is hazard-only: a distant object label would contradict
    // the mobility cadence, so only close/near detections interrupt it.
    if (state.walkingMode && fast.proximity == ProximityLevel.none) return;
    final text = fast.text!;
    if (text == _lastSpokenLine) return;
    _lastSpokenLine = text;
    emit(state.copyWith(
      beats: [
        ...state.beats,
        NarrationBeat(
          text: text,
          elapsedSeconds: state.elapsed,
          source: 'fast',
          priority: fast.proximity != ProximityLevel.none,
        ),
      ],
      clearNotice: true,
    ));
    _say(text);
  }

  /// One vision tick: grab a frame, describe it, speak it.
  Future<void> _analyseFrame() async {
    if (state.stage != LiveStage.live) return;
    // Paused by the user ("توقف"): no sampling, no speaking, no quota burn.
    if (state.narrationPaused) return;
    // One request at a time. A cloud round-trip can be slower than the timer, and
    // overlapping calls would analyse frames the user has already walked past
    // (and burn quota doubling up on the same scene).
    if (_visionBusy) {
      AppLogger.instance.log('vision', 'cycle skipped (previous request pending)');
      return;
    }
    _visionBusy = true;
    final generation = _visionGeneration;
    try {
      final jpeg = await _frames.grab();
      if (jpeg == null || _stale(generation)) return;
      final arabic = _voiceLocale.startsWith('ar');
      final descriptionFuture = _vision.describe(
        jpeg,
        arabic: arabic,
        walking: state.walkingMode,
      );
      // Two-tier narration: if the cloud is still thinking after
      // [_fastInterimDelay], first speak the instant on-device label line so
      // the user is never left in silence, then speak the rich description
      // when it lands (the repeat guard below suppresses it if it turns out
      // to be the same sentence). Skipped when the user already chose
      // on-device descriptions (that path *is* the fast line).
      VisionDescription description;
      // In Walking Mode the interim is hazard-only (see _speakFastInterim):
      // a close/near on-device detection is spoken at once, everything else
      // waits for the cloud sentence.
      final useInterim =
          _vision.preference != VisionProviderPreference.onDevice;
      if (useInterim) {
        final raced = await Future.any<Object?>([
          descriptionFuture.then<Object?>((value) => value),
          Future<Object?>.delayed(_fastInterimDelay),
        ]);
        if (raced is VisionDescription) {
          description = raced;
        } else {
          await _speakFastInterim(jpeg, arabic: arabic, generation: generation);
          description = await descriptionFuture;
        }
      } else {
        description = await descriptionFuture;
      }
      if (_stale(generation) || state.stage != LiveStage.live) return;
      if (description.hasText) {
        _visionMisses = 0;
        final text = description.text!;
        if (state.walkingMode && !_shouldAnnounceWalking(text, description.proximity)) {
          return;
        }
        // The same scene re-described every 2.8 s is noise, not narration: a
        // blind user hears the identical sentence again and again and loses the
        // one that mattered. Only a changed description is spoken again (hazards
        // in Walking Mode have their own repeat cadence above).
        if (!state.walkingMode && text == _lastSpokenLine) {
          AppLogger.instance.log('vision', 'repeat suppressed: $text');
          return;
        }
        _lastSpokenLine = text;
        emit(state.copyWith(
          beats: [
            ...state.beats,
            NarrationBeat(
              text: text,
              elapsedSeconds: state.elapsed,
              source: 'vision',
              priority: _soundsUrgent(text) || description.proximity != ProximityLevel.none,
            ),
          ],
          clearNotice: true,
        ));
        // Straight into the voice queue: text on screen is useless to a blind user.
        _sayWithAlert(text, description.proximity);
      } else {
        _visionMisses++;
        AppLogger.instance.log(
          'vision',
          'no description this frame (${description.note ?? description.source.name})',
        );
        // Notice + one spoken line, not a stream of them: a network hiccup must
        // never turn into a wall of chatter, and it must never kill the session.
        if (_visionMisses == 2) {
          emit(state.copyWith(notice: 'live_assist_vision_nothing'));
          _say(_spoken('vision_unavailable', _voiceLocale));
        }
      }
    } finally {
      _visionBusy = false;
    }
  }

  bool _soundsUrgent(String text) =>
      text.contains('احترس') || text.contains('Careful') || text.contains('watch');

  /// Releases everything a session may have acquired. Safe to call repeatedly and
  /// safe after a partial failure (each step is optional).
  Future<void> _teardown() async {
    _visionTimer?.cancel();
    _visionTimer = null;
    _visionMisses = 0;
    // Close the ear first: a recogniser left running after a session keeps the
    // microphone hot and can deliver stray phrases into the next one.
    try {
      await _stt.stop();
    } on Object catch (e) {
      AppLogger.instance.log('stt', 'stop on teardown failed: $e');
    }
    if (!isClosed) emit(state.copyWith(listening: false, narrationPaused: false));
    _ticker?.cancel();
    _ticker = null;
    await _beatSub?.cancel();
    _beatSub = null;
    await _eventSub?.cancel();
    _eventSub = null;
    try {
      await _engine?.dispose();
    } on Object catch (e) {
      AppLogger.instance.log('live', 'engine dispose failed: $e');
    }
    _engine = null;
    try {
      await _bridge.disableAec();
      await _bridge.disableNoiseSuppressor();
      await _bridge.stopScreenShareService();
      await _bridge.stopAudioRecordingService();
    } on Object catch (e) {
      AppLogger.instance.log('live', 'native teardown failed: $e');
    }
  }

  void _onEvent(LiveSessionEvent event) {
    final events = [...state.events, event];
    switch (event.type) {
      case LiveSessionEventType.uplinkDegraded:
        emit(state.copyWith(events: events, degraded: true));
      case LiveSessionEventType.uplinkRecovered:
        emit(state.copyWith(events: events, degraded: false));
      case LiveSessionEventType.timeout:
      case LiveSessionEventType.limitReached:
        emit(state.copyWith(events: events, stage: LiveStage.failed));
      case LiveSessionEventType.ended:
        emit(state.copyWith(events: events));
      default:
        emit(state.copyWith(events: events));
    }
  }

  Future<void> toggleMicrophone() async {
    final next = !state.micOn;
    if (next) {
      // Unmuting re-checks the permission: it may have been denied at start, or
      // revoked from the system while the session was running.
      final granted = await _permissions.ensureMicrophone();
      if (!granted) {
        emit(state.copyWith(notice: 'live_assist_microphone_unavailable'));
        return;
      }
      final started = await _bridge.startAudioRecordingService();
      // Only claim the notice is resolved when the microphone service really came up.
      emit(state.copyWith(clearNotice: started));
    } else {
      await _bridge.stopAudioRecordingService();
    }
    await _engine?.setMicrophoneEnabled(next);
    emit(state.copyWith(micOn: next));
    _say(next ? _spoken('mic_on', _voiceLocale) : _spoken('mic_off', _voiceLocale));
  }

  Future<void> toggleScreenShare() async {
    if (state.screenSharing) {
      await _bridge.stopScreenShareService();
      await _engine?.stopScreenShare();
      emit(state.copyWith(screenSharing: false, clearNotice: true));
    } else {
      await _startScreenShareInternal();
    }
  }

  /// Screen capture needs a MediaProjection consent token on Android 14+; when the
  /// OS refuses the typed foreground service we keep the simulated share running
  /// and say so, instead of failing the whole session.
  Future<void> _startScreenShareInternal() async {
    final started = await _bridge.startScreenShareService();
    await _engine?.startScreenShare();
    final reason = started ? null : await _bridge.screenShareLastError();
    AppLogger.instance.log(
      'live',
      'screen share native=$started${reason == null ? '' : ' ($reason)'}',
    );
    emit(state.copyWith(
      screenSharing: true,
      notice: started ? null : 'live_assist_screen_share_simulated',
      clearNotice: started,
    ));
  }

  Future<void> toggleGlassesVideo() async {
    if (state.glassesVideo) {
      await _engine?.stopGlassesVideo();
      emit(state.copyWith(glassesVideo: false));
      return;
    }
    await _engine?.startGlassesVideo();
    emit(state.copyWith(glassesVideo: true));
  }

  Future<void> startRecording() async {
    final sessionId = _sessionId;
    if (sessionId == null) return;
    final result = await _repo.startRecording(sessionId);
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (recording) => emit(state.copyWith(recording: recording)),
    );
  }

  Future<void> stopRecording() async {
    final recording = state.recording;
    if (recording == null) return;
    final result = await _repo.endRecording(recording.id);
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (finished) => emit(state.copyWith(recording: finished)),
    );
  }

  /// Ends the session, tears down native resources and finalises the recording.
  Future<void> endSession() async {
    if (state.stage == LiveStage.ending) return;
    emit(state.copyWith(stage: LiveStage.ending));
    await _teardown();
    await _tts.stop();
    await stopRecording();
    emit(state.copyWith(stage: LiveStage.ended, screenSharing: false, glassesVideo: false));
    AppLogger.instance.log('live', 'session ended after ${state.elapsedLabel}');
    _say(_spoken('ended', _voiceLocale));
  }

  Future<void> reset() async {
    await endSession();
    emit(const LiveAssistState());
    _loadPreferences();
  }

  bool get mounted => !isClosed;

  @override
  Future<void> close() async {
    await _teardown();
    unawaited(_stt.dispose());
    return super.close();
  }
}
