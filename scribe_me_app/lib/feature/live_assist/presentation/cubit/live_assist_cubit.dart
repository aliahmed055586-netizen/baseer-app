import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/voice/live_assist_bridge.dart';

import '../../../../core/error/failures.dart';
import '../../../../core/models/media_models.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/chime_service.dart';
import '../../../../core/services/live_assist_engine.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/vision_service.dart';
import '../../../../core/services/frame_grabber.dart';
import '../../../../core/services/scene_monitor.dart';
import '../../../../core/services/scene_memory.dart';
import '../../../../core/services/object_search.dart';
import '../../../../core/services/platform_bridge.dart';
import '../../../../core/services/speech_service.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../core/services/voice_intent.dart';
import '../../../../core/services/vibration_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../data/repositories/live_assist_repository.dart';

enum DescriptionMode {
  concise('مختصر'), detailed('تفصيلي'), interactive('تفاعلي');
  const DescriptionMode(this.label);
  final String label;
}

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
    this.descriptionMode = DescriptionMode.concise,
    this.listening = false,
    this.searchTarget = '',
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

  final String? notice;

  final String personality;
  final String speed;
  final String language;

  /// Walking & Navigation Mode: hazard-only narration, faster sampling, and a
  /// gentle chime + haptic before each warning (see [toggleWalkingMode]).
  final DescriptionMode descriptionMode;
  final bool walkingMode;

  /// True while the microphone is open so the user can cut in (barge-in).
  final bool listening;

  /// Automatic narration paused by voice ("توقف") or by the control; resumed with
  /// "كمل" / "استمر".
  final bool narrationPaused;
  final String searchTarget;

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
    DescriptionMode? descriptionMode,
    bool? listening,
    bool? narrationPaused,
    String? searchTarget,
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
        descriptionMode: descriptionMode ?? this.descriptionMode,
        listening: listening ?? this.listening,
        narrationPaused: narrationPaused ?? this.narrationPaused,
        searchTarget: searchTarget ?? this.searchTarget,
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
        descriptionMode,
        listening,
        narrationPaused,
        searchTarget,
        beats,
        voices,
        events.length,
      ];
}

enum LiveStage { idle, preparing, live, ending, ended, failed }

/// Phone-camera sessions do not require an SFU or a server-issued room.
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

  void _say(String text, {String? locale, bool priority = false, bool statusOnly = false, bool Function()? valid, SceneUpdate? update}) {
    if (_closing || isClosed) return;
    final code = locale ?? _voiceLocale;
    final generation = _speechGeneration;
    _speech = _speech.then((_) async {
      // A barge-in or a stop command happened while this line sat in the queue:
      // drop it rather than talk over the user.
      if (generation != _speechGeneration || valid?.call() == false) {
        if (update != null) _memory.complete(update, false);
        AppLogger.instance.log('live', 'queued utterance dropped (superseded)');
        return;
      }
      _statusSpeech = statusOnly;
      _markSpeaking(true, visual: valid != null);
      var spoken = false;
      try {
        spoken = await _tts.speakWhileCurrent(text, localeCode: code,
            valid: () => generation == _speechGeneration && (valid?.call() ?? true),
            liveScene: true, localOnly: statusOnly || (priority && update != null));
      } finally {
        if (update != null) _memory.complete(update, spoken);
        if (generation == _speechGeneration) _markSpeaking(false);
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
  void _sayWithAlert(SceneUpdate update, ProximityLevel level, bool Function() valid) {
    final text = update.line;
    if (level != ProximityLevel.none) {
      if (_speaking) {
        _speechGeneration++;
        _speech = Future.value();
        unawaited(_tts.stop());
      }
      unawaited(_vibration.hazard(level));
    }
    final times = chimeCountFor(level);
    if (times == 0) {
      _say(text, valid: valid, update: update);
      return;
    }
    final generation = _speechGeneration;
    _speech = _speech
        .then((_) async {
          if (generation != _speechGeneration || !valid()) {
            _memory.complete(update, false);
            AppLogger.instance.log('live', 'queued alert dropped (superseded)');
            return false;
          }
          _markSpeaking(true, visual: true);
          var spoken = false;
          try {
            // Haptics are immediate. Do not consume the frame lifetime waiting
            // for a second tone or a slow audio plugin before speaking.
            await _chime.play(times: times).timeout(
              const Duration(milliseconds: 120), onTimeout: () {});
            if (!valid()) return false;
            spoken = await _tts.speakWhileCurrent(text, localeCode: _voiceLocale,
                liveScene: true, localOnly: true, valid: () => generation == _speechGeneration && valid());
            return spoken;
          } finally {
            _memory.complete(update, spoken);
            if (generation == _speechGeneration) _markSpeaking(false);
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
  DateTime? _speechEndedAt;

  bool get isSpeaking => _speaking;
  int get bargeInCount => _stt.interruptionCount;

  bool _statusSpeech = false;
  bool _visualSpeech = false;
  void _markSpeaking(bool value, {bool visual = false}) {
    if (!value) _statusSpeech = false;
    _visualSpeech = value && visual;
    _speaking = value;
    if (!value) _speechEndedAt = DateTime.now();
  }

  /// Barge-in / "توقف" entry point: cut the voice off now, not after the sentence.
  Future<void> cancelSpeech({String reason = 'user request'}) async {
    _speechGeneration++;
    _resample?.cancel();
    _speech = Future.value();
    // Also invalidate in-flight vision: a description already on the wire would
    // otherwise land after the stop and be spoken anyway, which is exactly the
    // "locked into finishing the cycle" the user reported.
    _invalidateVision();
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
    if (_closing) return;
    // One recogniser for the whole app. Opening a second here is what left Go Live
    // silent until a session started, and what made one phrase arrive twice.
    if (_globalMicOwns()) {
      AppLogger.instance.log('live', 'listening via the app-wide microphone');
      final active = _stt.isListening || _stt.keepAlive;
      if (!isClosed) emit(state.copyWith(listening: active, micOn: active));
      return;
    }
    _stt
      ..onResult = _onSpeechResult
      ..onSpeechDetected = () {}; // sound level changes are far too noisy to gate on
    final session = _session;
    final ready = await _stt.init();
    if (session != _session || isClosed) return;
    if (!ready) {
      AppLogger.instance.log('stt', 'no recogniser — barge-in unavailable');
      if (announce && !isClosed) emit(state.copyWith(notice: 'live_assist_stt_unavailable'));
      return;
    }
    await _stt.listen(pauseFor: _livePauseFor);
    if (session != _session || isClosed) return;
    emit(state.copyWith(listening: _stt.isListening));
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
          if (!isClosed) emit(state.copyWith(listening: listening, micOn:listening));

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
    if (!isClosed && state.listening) _say(_spoken('listening_on', _voiceLocale));
  }

  /// Every recognised phrase lands here — partials drive barge-in, finals become
  /// commands or questions.
  void _onSpeechResult(String text, bool isFinal) {
    if (_closing || !state.isLive || !state.micOn) return;
    final normalized = VoiceIntentParser.normalize(text);
    final guarded = _tts.speaking.value || _speaking || (_speechEndedAt != null &&
        DateTime.now().difference(_speechEndedAt!).inMilliseconds < 400);
    if (guarded && ' ${VoiceIntentParser.normalize(_tts.lastOutput)} '.contains(' $normalized ')) return;
    final stop = VoiceIntentParser.isUrgentStop(text);
    final addressed = VoiceIntentParser.addressed(text);
    if (guarded && !stop && !addressed) return;
    if (stop || (addressed && guarded)) {
      _stt.noteInterruption();
      unawaited(pauseNarration());
    }
    if (!isFinal || (stop && !VoiceIntentParser.wantsExplanation(text))) return;
    final command = addressed ? VoiceIntentParser.withoutWake(text) : text;
    if (command.isNotEmpty) unawaited(submitSpokenQuery(command));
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
    final requested = switch (VoiceIntentParser.withoutWake(transcript)) {
      'وصف مختصر' || 'الوصف المختصر' || 'اختصر الوصف' => DescriptionMode.concise,
      'وصف تفصيلي' || 'الوصف التفصيلي' || 'وصف مفصل' => DescriptionMode.detailed,
      'وصف تفاعلي' || 'الوصف التفاعلي' || 'اسال بس' => DescriptionMode.interactive,
      _ => null,
    };
    if (requested != null) return setDescriptionMode(requested);
    if (ObjectSearch.cancelRequested(transcript)) {
      if (_search != null || state.searchTarget.isNotEmpty) return pauseNarration();
      _searchTurn++;
      return;
    }
    final target = ObjectSearch.requestedTarget(transcript);
    if (target != null) return findObject(target);
    final intent = VoiceIntentParser.classify(transcript);
    final compound = intent == VoiceIntent.stop &&
        VoiceIntentParser.wantsExplanation(transcript);
    AppLogger.instance.log(
      'live',
      'spoken intent=${intent.name}${compound ? ' + explain' : ''}',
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
    _dropSearch();
    if (state.narrationPaused) {
      await cancelSpeech(reason: 'paused question interrupted');
      return;
    }
    // Bump before emitting so an in-flight analysis sees the change the moment
    // its await returns.
    emit(state.copyWith(narrationPaused: true, searchTarget:''));
    _visionTimer?.cancel();
    _visionTimer = null;
    await cancelSpeech(reason: 'pause command');
    AppLogger.instance.log('live', 'narration paused (voice or control)');
  }

  Future<void> setDescriptionMode(DescriptionMode mode) async {
    if (_closing || isClosed || state.walkingMode || state.stage == LiveStage.preparing ||
        state.stage == LiveStage.ending || mode == state.descriptionMode) return;
    _dropSearch();
    _visionTimer?.cancel();
    final silence = cancelSpeech(reason: 'description mode');
    final generation = _visionGeneration;
    _memory.clear();
    _lastCapture = -5000;
    emit(state.copyWith(descriptionMode: mode, beats: const [], searchTarget: '',
        narrationPaused: mode == DescriptionMode.interactive, clearNotice: true));
    await silence;
    if (!_stale(generation) && _tabVisible() && !state.narrationPaused) _startVisionLoop();
  }

  Future<void> resumeNarration() async {
    if (_search != null || (state.beats.isNotEmpty && state.beats.last.source == 'find')) {
      await pauseNarration();
      if (!_closing && !isClosed) emit(state.copyWith(beats:const []));
    }
    if (_closing || isClosed) return;
    if (!state.narrationPaused) {
      _say(_spoken('narration_running', _voiceLocale));
      return;
    }
    emit(state.copyWith(narrationPaused: false,
        descriptionMode: state.descriptionMode == DescriptionMode.interactive
            ? DescriptionMode.concise : state.descriptionMode));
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
    if (_closing || !_tabVisible()) return false;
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

  ObjectSearch? _search;
  Timer? _searchTimer;
  int _searchTurn = 0;
  bool get _arabic => _voiceLocale.startsWith('ar');

  void _dropSearch() {
    _searchTurn++;
    _searchTimer?.cancel();
    _searchTimer = null;
    _search = null;
  }

  Future<void> findObject(String target) async {
    if (_closing || isClosed || !_tabVisible() || !ObjectSearch.validTarget(target)) return;
    if (state.walkingMode || !_vision.hasSceneProvider) {
      final warning = state.walkingMode
          ? (_arabic ? 'اقفل وضع المشي الأول عشان تبدأ البحث.' : 'Turn off walking mode before searching.')
          : (_arabic ? 'البحث محتاج خدمة رؤية متصلة.' : 'Search needs a connected vision service.');
      _say(warning, priority: true);
      emit(state.copyWith(notice:state.walkingMode ? 'find_walking' : 'find_offline'));
      return;
    }
    final turn = ++_searchTurn;
    if (!await _ensureLiveForVision(reason:'find') || turn != _searchTurn ||
        _closing || isClosed || !_tabVisible() || state.walkingMode) return;
    _dropSearch();
    _visionTimer?.cancel();
    final silence = cancelSpeech(reason:'object search');
    final search = ObjectSearch(target);
    _search = search;
    _lastCapture = -2000;
    emit(state.copyWith(searchTarget:target, narrationPaused:false,
        beats:const [], clearNotice:true));
    _searchTimer = Timer(ObjectSearch.limit, () {
      if (identical(_search, search)) _finishSearch(ImageRegion.unknown);
    });
    _startVisionLoop();
    await silence;
    if (identical(search, _search) && !_obscured && _tabVisible()) {
      _say(_arabic ? 'بدور على $target في الصورة.' : 'Searching the image for $target.', priority:true);
    }
  }

  // Stop sampling after a result. Never silently keep uploading general scenes.
  void _finishSearch(ImageRegion? region, {Stopwatch? frameAge}) {
    final target = _search?.target;
    if (target == null || _closing || isClosed || !state.isLive) return;
    _dropSearch();
    _visionTimer?.cancel();
    _resample?.cancel();
    _invalidateVision();
    final scene = ++_scene;
    final message = region == null
        ? (_arabic ? 'خدمة البحث مش متاحة دلوقتي.' : 'Search is unavailable right now.')
        : '$target: ${ObjectSearch.location(region, _arabic)}';
    emit(state.copyWith(searchTarget:'', narrationPaused:true, clearNotice:true,
      beats:[NarrationBeat(text:message,source:'find',elapsedSeconds:state.elapsed)]));
    if (!_tabVisible()) return;
    final age = Stopwatch()..start();
    _say(message,priority:true,valid:()=>state.isLive && _tabVisible() &&
        scene==_scene && age.elapsed < const Duration(seconds:3) &&
        (frameAge == null || frameAge.elapsed < ObjectSearch.frameLimit));
  }

  Future<void> _searchFrame(ObjectSearch search, Uint8List jpeg, CancelToken token,
      Stopwatch age, bool Function() current) async {
    final captureMs = _lastCapture;
    search.frames++;
    final region = await _vision.locate(jpeg,search.target,
        cancelToken:token,prepared:_frames.usesPreview)
        .timeout(ObjectSearch.frameLimit - age.elapsed);
    if (!identical(search,_search) || !current()) return;
    if (region == null || age.elapsed >= ObjectSearch.frameLimit || token.isCancelled) {
      _finishSearch(null);
      return;
    }
    final confirmed = search.observe(region,captureMs);
    if (confirmed != null) {
      _finishSearch(confirmed, frameAge:age);
    } else if (search.frames >= ObjectSearch.maxFrames) {
      _finishSearch(ImageRegion.unknown);
    }
  }

  Future<void> answerQuestion(String question) async {
    final target = ObjectSearch.requestedTarget(question);
    if (target != null) return findObject(target);
    if (question.trim().isNotEmpty) await _queryCamera('ask', question: question);
  }

  Future<void> explainCurrentFrame() => _queryCamera('explain');
  Future<void> readCurrentFrame() => _queryCamera('ocr');

  bool _stale(int generation) => isClosed || _closing || !state.isLive ||
      generation != _visionGeneration;

  // An explicit question takes precedence over background narration. The user
  // may still request OCR while paused. Never read a result from a previous lens.
  Future<void> _queryCamera(String tag, {String? question}) async {
    if (_search != null) await pauseNarration();
    final before = _visionGeneration;
    final alreadyLive = state.isLive;
    if (!await _ensureLiveForVision(reason: tag)) {
      if (!_closing && !isClosed) _say(_spoken('vision_unavailable', _voiceLocale));
      return;
    }
    if (_closing || !state.isLive || (alreadyLive && before != _visionGeneration)) return;
    _invalidateVision();
    final generation = _visionGeneration;
    final token = CancelToken();
    _inFlight = token;
    try {
      await _frames.waitForCamera();
      if (_stale(generation)) return;
      if(_obscured){_miss('scene_obscured');return;}
      final revision = _frames.revision;
      final preference=_vision.preference;
      bool current() => !_stale(generation) && revision == _frames.revision && _tabVisible() && preference==_vision.preference;
      final age = Stopwatch()..start();
      final jpeg = await _frames.grabDetail();
      if (!current()) return;
      if (jpeg == null) {
        AppLogger.instance.log('vision', 'question without a frame');
        _miss('camera_unavailable');
        return;
      }
      final limit = Duration(seconds: state.walkingMode ? 2 : tag == 'ocr' ? 20 : 5);
      if (age.elapsed >= limit) throw TimeoutException('capture expired');
      final description = await _vision.queryCamera(jpeg, tag: tag, question: question,
          arabic: _voiceLocale.startsWith('ar'), cancelToken: token).timeout(limit - age.elapsed);
      if (!current()) return;
      if (age.elapsed >= limit || !description.hasText || description.source == VisionSource.unavailable ||
          (tag != 'ocr' && VisionService.unsafeDirection.hasMatch(description.text!))) {
        _miss('live_assist_vision_nothing');
        return;
      }
      _visionMisses = 0;
      _scene++;
      _speechGeneration++;
      _speech = Future.value();
      _markSpeaking(false);
      await _tts.stop();
      if (!current() || age.elapsed >= limit) return;
      emit(state.copyWith(beats: [
        ...state.beats.skip(state.beats.length > 49 ? state.beats.length - 49 : 0),
        NarrationBeat(text: description.text!, elapsedSeconds: state.elapsed,
            source: tag, analysisMs:age.elapsedMilliseconds, priority: tag == 'ocr'),
      ], clearNotice: true));
      _say(description.text!, valid: () => current() && age.elapsed < limit);
    } on Object {
      if (!_stale(generation)) _miss('live_assist_vision_nothing');
    } finally {
      token.cancel();
      if (identical(_inFlight, token)) _inFlight = null;
    }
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
      'started': 'Starting camera.',
      'mic_unavailable': 'Microphone unavailable.',
      'mic_on': 'Microphone live.',
      'mic_off': 'Microphone muted.',
      'ended': 'Live Assist session ended.',
      'language_set': 'English voice enabled.',
      'vision_unavailable':
          'I could not analyse the picture just now. I will try again.',
      'walking_unavailable': 'Walking alerts require a connected vision provider.',
      'walking_on': 'Walking mode selected. Never rely on these alerts alone.',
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
      'voice_preview': 'إزيّك، أنا بَصير. هاقولّك إيه اللي ظاهر في الصورة.',
      'started': 'الكاميرا شغّالة.',
      'mic_unavailable': 'الميكروفون مش متاح.',
      'mic_on': 'الميكروفون شغال.',
      'mic_off': 'قفلت الميكروفون.',
      'ended': 'خلصت الجلسة.',
      'language_set': 'شغلتلك الصوت العربي.',
      'vision_unavailable': 'تعذّر تحليل المشهد دلوقتي.',
      'walking_unavailable': 'تنبيهات المشي مش متاحة.',
      'walking_on': 'شغلتلك وضع المشي. ما تعتمدش على التنبيهات لوحدها.',
      'walking_off': 'وقفت وضع المشي',
      'listening_on': 'الميكروفون مفتوح، اتكلم معايا وقت ما تحب.',
      'listening_off': 'قفلت الميكروفون.',
      'narration_paused': 'وقفت. قول كمل لما تحب أكمل.',
      'narration_resumed': 'ماشي، كملت.',
      'narration_running': 'الوصف شغّال.',
    },
  };

  String _spoken(String key, String language) {
    final lang = language.contains('-') ? language.split('-').first : language;
    return _spokenL10n[lang]?[key] ?? _spokenL10n['en']?[key] ?? key;
  }

  int _session = 0;
  bool _closing = false;
  CancelToken? _inFlight;
  int _scene = 0;

  void _invalidateVision() {
    _memory.clear();
    _visionGeneration++;
    _inFlight?.cancel();
    _inFlight = null;
  }

  Timer? _ticker;

  /// Scene-analysis loop: every tick grabs a frame, asks the vision service what
  /// is in it, and speaks the answer. This is what replaced the canned script.
  Timer? _visionTimer;
  int _visionMisses = 0;
  final _memory = SceneMemory();

  /// Walking & Navigation Mode: hazard-focused narration, tighter sampling, and a
  /// gentle chime + haptic before every warning.
  ///
  /// Confirmed out loud, because the whole point is that the user is not looking
  /// at the screen. The mode is deliberately not persisted: it starts off each
  /// launch, so narration never silently switches to hazard-only rules.
  bool _changingMode = false;

  Future<void> toggleWalkingMode() async {
    if (_changingMode || isClosed || _closing || !_tabVisible() ||
        state.stage == LiveStage.ending || state.stage == LiveStage.preparing) return;
    _changingMode = true;
    try {
      final next = !state.walkingMode;
      final gateway = _vision.gateway;
      if (next && !_vision.hasSceneProvider && gateway != null &&
          _vision.preference != VisionProviderPreference.onDevice) {
        final session = _session;
        await gateway.reconnect();
        if (_closing || isClosed || !_tabVisible() || session != _session) return;
      }
      if (next && !_vision.hasSceneProvider) {
        emit(state.copyWith(notice: 'walking_unavailable'));
        _say(_spoken('walking_unavailable', _voiceLocale), priority: true);
        return;
      }
      if (next && !state.isLive) {
        await _beginSession(walking: true);
        if (!state.isLive || !state.walkingMode || !_tabVisible()) return;
      } else {
        _dropSearch();
        _visionTimer?.cancel();
        final session = _session;
        await cancelSpeech(reason: 'switch walking mode');
        if (_closing || isClosed || session != _session || !_tabVisible()) return;
        _memory.clear();
        _lastCapture = -5000;
        _lastObjectCue = -6000;
        emit(state.copyWith(walkingMode: next,
          descriptionMode: next ? DescriptionMode.concise : state.descriptionMode, searchTarget: '', beats: const [],
          narrationPaused: next ? false : state.narrationPaused, clearNotice: true));
        if (state.isLive) _startVisionLoop();
      }
      if (next) {
        unawaited(_chime.init());
        await _vibration.confirmWalkingMode().timeout(
          const Duration(milliseconds: 200), onTimeout: () {});
        if (!state.walkingMode || isClosed || _closing || !_tabVisible()) return;
      }
      _say(_spoken(next ? 'walking_on' : 'walking_off', _voiceLocale), priority: true);
    } finally {
      _changingMode = false;
    }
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
    if (isClosed || _closing) return;
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (voices) => emit(state.copyWith(
            voices: voices,
            // Default to an Arabic voice: `firstOrNull` used to pick Aria (en),
            // which silently pushed the whole narration into English.
            selectedVoiceId: voices.isEmpty ? null : state.selectedVoiceId ??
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
    await _tts.announce(_spoken('voice_preview', locale), localeCode: locale);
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

  Future<void> startSession({bool screenShare = false}) => _beginSession(screenShare: screenShare);

  Future<void> _beginSession({bool screenShare = false, bool walking = false}) async {
    if (_closing || isClosed || state.isLive || state.stage == LiveStage.preparing ||
        state.stage == LiveStage.ending) return;
    _lastMissCue.clear();
    _obscured=false;
    final session = ++_session;
    _invalidateVision();
    _speechGeneration++;
    emit(state.copyWith(stage: LiveStage.preparing, elapsed: 0, micOn: false,
        narrationPaused: false, clearFailure: true, clearNotice: true,
        clearRecording: true, beats: const [], events: const []));
    try {
      final mic = await _permissions.ensureMicrophone()
          .timeout(const Duration(seconds: 30), onTimeout: () => false);
      if (session != _session) return;
      if (walking && (!_tabVisible() || !_vision.hasSceneProvider)) {
        emit(state.copyWith(stage: LiveStage.idle, notice: 'walking_unavailable'));
        return;
      }
      emit(state.copyWith(stage: LiveStage.live, micOn: mic, walkingMode: walking,
          descriptionMode: walking ? DescriptionMode.concise : state.descriptionMode,
          narrationPaused: !walking && state.descriptionMode == DescriptionMode.interactive,
          notice: screenShare ? 'live_feature_unavailable' :
              mic ? null : 'live_assist_microphone_unavailable'));
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (session == _session && !isClosed) emit(state.copyWith(elapsed: state.elapsed + 1));
      });
      if (!walking && !mic) _say(_spoken('mic_unavailable', _voiceLocale), priority: true);
      _startVisionLoop();
      if (mic) unawaited(_startListening());
    } on Object catch (error, stack) {
      if (session != _session) return;
      AppLogger.instance.error('live', error, stack);
      await _teardown();
      if (session != _session) return;
      emit(state.copyWith(stage: LiveStage.failed,
          failure: const ServerFailure('تعذر بدء المساعدة المباشرة')));
      _say(_spoken('vision_unavailable', _voiceLocale));
    }
  }

  static const _normalInterval = Duration(milliseconds: 1500);
  static const _walkingInterval = Duration(milliseconds: 900);

  static Duration samplingInterval({required bool walking,required bool searching, required bool saveData}) {
    if(walking)return _walkingInterval;
    if(searching || !saveData)return _normalInterval;
    return const Duration(seconds:4);
  }
  Duration get _visionInterval => samplingInterval(walking:state.walkingMode,
    searching:_search!=null,saveData:_prefs.saveData);

  void cameraSuspended() {
    if (_closing || isClosed || !state.isLive) return;
    _obscured=false;
    final searching = _search != null;
    _dropSearch();
    _visionTimer?.cancel();
    unawaited(cancelSpeech(reason: 'camera suspended'));
    // A hidden tab may be in the middle of a widget rebuild.
    scheduleMicrotask(() {
      if (searching && !_closing && state.isLive && _search == null) {
        emit(state.copyWith(searchTarget:'', narrationPaused:true));
      }
      if (!_closing && state.isLive && !_frames.isAttached) {
        emit(state.copyWith(beats: const [], notice: 'camera_unavailable'));
      }
    });
  }

  bool _obscured=false;
  final _clock=Stopwatch()..start();
  int _lastCapture=-5000;
  int _lastObjectCue=-6000;
  Timer? _resample;

  /// A fresh orientation, a large sustained visual change, or an unusable
  /// preview invalidates both network results and audio already queued.
  void sceneEvent(SceneEvent event){
    if(isClosed || _closing || !state.isLive || !_tabVisible() || event==SceneEvent.unchanged)return;
    _search?.resetCandidate();
    _obscured=event==SceneEvent.obscured;
    _resample?.cancel();
    final interrupt = _visualSpeech;
    _scene++;
    _visionMisses=0;
    if(interrupt){
      unawaited(cancelSpeech(reason:'preview changed'));
    } else {
      // Invalidate queued descriptions without cutting off a control prompt.
      _invalidateVision();
    }
    if(_obscured && !state.narrationPaused){_miss('scene_obscured');return;}
    emit(state.copyWith(beats:const [],clearNotice:true));
    if(state.narrationPaused)return;
    // Debounce camera pans without triggering an upload for each movement.
    final wait=(_visionInterval.inMilliseconds-(_clock.elapsedMilliseconds-_lastCapture)).clamp(100,_visionInterval.inMilliseconds).toInt();
    _resample=Timer(Duration(milliseconds:wait),()=>unawaited(_analyseFrame()));
  }

  /// Independent of cloud latency. A tracked image region is NOT proof of
  /// proximity, danger or a clear path; report only its location in the frame.
  void localObject(){
    if(isClosed || _closing || !state.isLive || !_tabVisible() || !_frames.usesPreview ||
        _obscured || state.narrationPaused || !state.walkingMode ||
        _clock.elapsedMilliseconds-_lastObjectCue<5000)return;
    _lastObjectCue=_clock.elapsedMilliseconds;
    final rev=_frames.revision;
    final scene=_scene;
    final observed=_lastObjectCue;
    final text=_voiceLocale.startsWith('ar')?'فيه جسم في نُصّ الصورة. المسافة مش معروفة.':'Object in the center of the image. Distance unknown.';
    unawaited(_vibration.wave(const [0,40]));
    if (_speaking) return;
    _say(text,priority:true,valid:()=>scene==_scene && state.isLive && state.walkingMode && !_obscured &&
        !state.narrationPaused && rev==_frames.revision && _clock.elapsedMilliseconds-observed<900);
  }

  void cameraReady() {
    if (_closing || isClosed || !state.isLive) return;
    if (!state.walkingMode && state.micOn && _frames.isAttached && _tabVisible()) {
      _say(_spoken('started', _voiceLocale), valid: () => state.isLive &&
          _frames.isAttached && _tabVisible() && !state.walkingMode);
    }
    if (state.narrationPaused) return;
    _memory.clear();
    _search?.resetCandidate();
    _lastCapture=-5000;
    _lastObjectCue=-6000;
    _startVisionLoop();
  }

  void cameraUnavailable() {
    if (_closing || isClosed || !state.isLive || state.narrationPaused) return;
    _visionTimer?.cancel();
    _invalidateVision();
    _miss('camera_unavailable');
  }

  final _lastMissCue = <String, int>{};

  void _miss(String key) {
    if (_search != null) {
      _dropSearch();
      _visionTimer?.cancel();
      emit(state.copyWith(searchTarget:'', narrationPaused:true));
    }
    _memory.clear();
    _scene++;
    if (_visionMisses++ > 0 && state.notice == key) return;
    if (_visualSpeech) {
      _speechGeneration++;
      _markSpeaking(false);
      _speech = Future.value();
      unawaited(_tts.stop());
    }
    emit(state.copyWith(notice: key, beats: const []));
    // Moving the phone resets scene memory, but must not restart a nagging
    // status loop. Keep notices visible and leave actual hazard cues untouched.
    final now = _clock.elapsedMilliseconds;
    if (now - (_lastMissCue[key] ?? -30000) < 20000) return;
    _lastMissCue[key] = now;
    _say(key=='scene_obscured'
        ? (_voiceLocale.startsWith('ar')?'الصورة مش واضحة.':'Image unclear. Check the lighting and lens.')
        : key == 'vision_no_labels'
        ? (_voiceLocale.startsWith('ar') ? 'مش قادر أحدد حاجة. ثبّت الكاميرا لحظة.' : 'No object identified. Hold the camera steady.')
        : key == 'walk_late'
        ? (_voiceLocale.startsWith('ar') ? 'الاتصال بطيء. مفيش تنبيه حديث.' : 'Slow connection. No fresh alert.')
        : key == 'camera_unavailable'
        ? (_voiceLocale.startsWith('ar') ? 'مش شايف دلوقتي. اتأكد من الكاميرا.' : 'Camera unavailable.')
        : key == 'walking_unavailable'
            ? _spoken('walking_unavailable', _voiceLocale)
            : _spoken('vision_unavailable', _voiceLocale),
        priority: true, statusOnly: true, valid: () => _visionMisses > 0 && state.isLive && state.notice == key);
  }

  void _startVisionLoop() {
    _visionTimer?.cancel();
    if (state.narrationPaused) return;
    _visionMisses = 0;
    if (_obscured) _miss('scene_obscured');
    if (state.narrationPaused) return;
    if (_frames.isAttached) unawaited(_analyseFrame());
    _visionTimer = Timer.periodic(_visionInterval, (timer) {
      if (!_frames.isAttached && timer.tick * _visionInterval.inMilliseconds < 4500) return;
      unawaited(_analyseFrame());
    });
  }

  // Only general AUTO descriptions may use ML Kit. If it finds nothing,
  // continue waiting for the original request within the same freshness limit.
  Future<VisionDescription> _withLocalBackup(Future<VisionDescription> request,
      Uint8List jpeg, bool arabic, CancelToken token, bool Function() current) async {
    final local = Completer<VisionDescription>();
    final timer = Timer(const Duration(milliseconds: 1700), () async {
      if (token.isCancelled || !current()) return;
      try {
        final result = await _vision.localLabels(jpeg, arabic: arabic);
        if (result.source == VisionSource.onDevice && result.hasText &&
            !VisionService.noSceneDetails(result.text) && current() && !token.isCancelled) {
          local.complete(result);
        }
      } on Object { /* keep the cloud request alive */ }
    });
    try {
      return await Future.any([request, local.future]);
    } finally {
      timer.cancel();
    }
  }

  Future<void> retryDescription() async {
    if (!state.isLive || state.walkingMode || !_tabVisible() || _closing ||
        state.narrationPaused || _search != null || !_frames.isAttached || _obscured) return;
    await cancelSpeech(reason: 'manual refresh');
    if (isClosed || _closing || !state.isLive || !_tabVisible() || state.narrationPaused || state.walkingMode) return;
    emit(state.copyWith(clearNotice: true, beats: const []));
    _lastCapture = -5000;
    _startVisionLoop();
  }

  /// One round trip at a time. Age includes capture, upload and the speech
  /// queue. Cancelling Dio also frees the next tick after a stalled connection.
  Future<void> _analyseFrame() async {
    if (_closing || isClosed || !state.isLive || !_tabVisible() || state.narrationPaused || _inFlight != null || _obscured) return;
    if (_frames.usesPreview && _clock.elapsedMilliseconds-_lastCapture < _visionInterval.inMilliseconds-50)return;
    if (!_frames.isAttached) {
      cameraUnavailable();
      return;
    }
    final generation = _visionGeneration;
    final revision = _frames.revision;
    final walking = state.walkingMode;
    final preference=_vision.preference;
    // Let a general description reach the speaker before replacing its scene.
    // Alerts keep sampling even during playback.
    if (!walking && _visualSpeech && !_statusSpeech) return;
    if (walking && !_vision.hasSceneProvider) {
      emit(state.copyWith(walkingMode: false));
      _miss('walking_unavailable');
      return;
    }
    _lastCapture=_clock.elapsedMilliseconds;
    final search = _search;
    if (search != null && search.frames >= ObjectSearch.maxFrames) {
      _finishSearch(ImageRegion.unknown);
      return;
    }
    final limit = search != null ? ObjectSearch.frameLimit : Duration(seconds: walking ? 2 : 5);
    final age = Stopwatch()..start();
    final token = CancelToken();
    _inFlight = token;
    bool current() => !_stale(generation) && preference==_vision.preference && _frames.revision == revision && _frames.isAttached && _tabVisible();
    final deadline = Timer(limit, () => token.cancel('expired frame'));
    try {
      final jpeg = await _frames.grab();
      if (!current()) return;
      if (jpeg == null || age.elapsed >= limit) {
        _miss('camera_unavailable');
        return;
      }
      final arabic = _voiceLocale.startsWith('ar');
      if (search != null) {
        await _searchFrame(search,jpeg,token,age,current);
        return;
      }
      // A stalled provider must not use up the entire frame lifetime.
      final canFallback = !walking && _vision.hasSceneProvider &&
          _vision.preference == VisionProviderPreference.auto;
      final budget = limit - age.elapsed;
      final captured=age.elapsedMilliseconds;
      final request = _vision.describe(jpeg, arabic: arabic, walking: walking,
          concise: !walking && state.descriptionMode == DescriptionMode.concise,
          prepared:_frames.usesPreview, cancelToken: token);
      final result = await (canFallback
          ? _withLocalBackup(request, jpeg, arabic, token, current)
          : request).timeout(budget);
      if (!current()) return;
      if (result.proximity == ProximityLevel.none && result.hasText &&
          VisionService.noSceneDetails(result.text)) {
        _miss('vision_no_labels');
        return;
      }
      if (!result.hasText || result.source == VisionSource.unavailable ||
          (walking && result.source != VisionSource.remote) || age.elapsed >= limit) {
        _miss(walking && (token.isCancelled || age.elapsed >= limit) ? 'walk_late'
            : result.note == 'nothing_recognised' ? 'vision_no_labels' : 'live_assist_vision_nothing');
        return;
      }
      if (_statusSpeech) {
        _speechGeneration++;
        _speech = Future.value();
        _markSpeaking(false);
        unawaited(_tts.stop());
      }
      _visionMisses = 0;
      final urgent = _soundsUrgent(result.text!) || result.proximity != ProximityLevel.none;
      final update = _memory.observe(result.text!,
          nowMs: _clock.elapsedMilliseconds, urgent: urgent, walking: walking,
          scope: '$revision/$_voiceLocale/$preference/${result.source}/${result.proximity}');
      if (update == null) return;
      final text = update.line;
      final scene = ++_scene;
      emit(state.copyWith(beats: [
        ...state.beats.skip(state.beats.length > 49 ? state.beats.length - 49 : 0),
        NarrationBeat(text: text, elapsedSeconds: state.elapsed,
            source: result.source.name, analysisMs:age.elapsedMilliseconds,
            priority: urgent),
      ], clearNotice: true));
      AppLogger.instance.log('vision', '${result.source.name}: capture=${captured}ms analysis=${age.elapsedMilliseconds-captured}ms');
      bool valid() {
        if (!current() || scene != _scene) return false;
        return age.elapsed < limit;
      }
      if (urgent && result.proximity == ProximityLevel.none) {
        if (_speaking) {
          _speechGeneration++;
          _speech = Future.value();
          unawaited(_tts.stop());
        }
        _say(text,priority:true,valid:valid,update:update);
      } else {
        _sayWithAlert(update, result.proximity, valid);
      }
    } on Object catch (error) {
      if (current()) {
        if (search != null) {
          _finishSearch(null);
        } else {
          _miss(walking && (error is TimeoutException || token.isCancelled) ? 'walk_late' : 'live_assist_vision_nothing');
        }
      }
    } finally {
      deadline.cancel();
      token.cancel();
      if (identical(token, _inFlight)) {
        _inFlight = null;
        // If analysis spanned a walking tick, don't idle until the next one.
        // Keep the same minimum upload spacing and never overlap requests.
        if (walking && _frames.usesPreview && current() && !state.narrationPaused &&
            !_obscured && age.elapsed >= _walkingInterval && _visionMisses == 0) {
          _resample?.cancel();
          _resample = Timer(const Duration(milliseconds: 60), () => unawaited(_analyseFrame()));
        }
      }
    }
  }

  static final _warning = RegExp(
    r'احترس|انتبه|خلي بالك|تحذير|خطر|\b(?:careful|watch out|warning|danger)\b',
    caseSensitive: false,
  );
  bool _soundsUrgent(String text) => _warning.hasMatch(text);

  /// Releases everything a session may have acquired. Safe to call repeatedly and
  /// safe after a partial failure (each step is optional).
  Future<void> _teardown() async {
    _dropSearch();
    _resample?.cancel();
    _visionTimer?.cancel();
    _visionTimer = null;
    _visionMisses = 0;
    final ownMic = !_globalMicOwns();
    if (ownMic) _stt.onResult = null;
    _ticker?.cancel();
    _ticker = null;
    await cancelSpeech(reason: 'session ended').timeout(const Duration(seconds: 2), onTimeout: () {});
    try {
      if (ownMic) await _stt.stop().timeout(const Duration(seconds: 2));
    } on Object catch (e) {
      AppLogger.instance.log('stt', 'stop on teardown failed: $e');
    }
    try {
      await Future.wait([
        _bridge.disableAec(), _bridge.disableNoiseSuppressor(),
        _bridge.stopScreenShareService(), _bridge.stopAudioRecordingService(),
      ]).timeout(const Duration(seconds: 2));
    } on Object catch (e) {
      AppLogger.instance.log('live', 'native teardown failed: $e');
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
    }
    if (!state.isLive || _closing) return;
    if (state.listening != next) await toggleListening();
    if (!state.isLive || _closing) return;
    emit(state.copyWith(micOn: state.listening));
  }

  Future<void> toggleScreenShare() async {
    emit(state.copyWith(screenSharing: false, notice: 'live_feature_unavailable'));
  }

  Future<void> endSession() async {
    if (_closing || state.stage == LiveStage.ending || state.stage == LiveStage.ended) return;
    final session = ++_session;
    emit(state.copyWith(stage: LiveStage.ending, walkingMode: false));
    await _teardown();
    if (session != _session) return;
    emit(state.copyWith(stage: LiveStage.ended, listening: false, micOn: false,
        narrationPaused: false, searchTarget:'', clearNotice: true, beats: const []));
    _say(_spoken('ended', _voiceLocale));
  }

  Future<void> reset() async {
    await endSession();
    if (_closing) return;
    emit(const LiveAssistState());
    _loadPreferences();
  }

  bool get mounted => !isClosed;

  @override
  Future<void> close() async {
    _closing = true;
    _session++;
    await _teardown();
    return super.close();
  }
}
