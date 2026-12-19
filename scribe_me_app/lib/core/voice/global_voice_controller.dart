import 'dart:async';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;

import '../services/app_logger.dart';
import '../services/baseer_prompts.dart';
import 'screen_announcements.dart';
import '../services/speech_service.dart';
import '../services/voice_intent.dart';
import '../services/object_search.dart';
import '../services/voice_ui_service.dart';
import 'ai_action_router.dart';
import 'ai_voice_action_executor.dart';
import 'voice_action.dart';
import 'voice_command.dart';

/// App-wide always-listening voice navigation.
///
/// One controller owns the microphone for the whole shell and routes recognised
/// phrases to navigation, document actions or Live Assist. The same recogniser
/// remains active during speech so explicit interruptions can be heard.
class GlobalVoiceController {
  GlobalVoiceController({
    SpeechService? stt,
    required VoiceUiService voice,
    this.ttsSpeaking,
  })  : _stt = stt ?? SpeechService(),
        _voice = voice;

  final SpeechService _stt;
  final VoiceUiService _voice;

  /// The TTS speaking flag, mirrored into [speaking] so recognition can ignore the
  /// app's own voice. Supplied by DI; null in tests, which set [speaking] directly.
  final ValueListenable<bool>? ttsSpeaking;

  /// The Live Assist tab index must match the shell.
  static const int liveTabIndex = 2;

  /// Wired by the shell.
  void Function(int index)? onNavigateTab;

  /// Wired by the shell: document actions and free-form questions.
  Future<void> Function(VoiceCommand command)? onDocumentCommand;
  Future<void> Function()? onDocumentStop;

  /// Supplied by the shell: the live app state sent with every AI request, so the
  /// model can resolve "ده" and "شغّله" instead of guessing.
  VoiceAppContext Function()? contextProvider;

  /// Handed to Live Assist: when Go Live is on screen, phrases that belong to the
  /// camera (read the text, describe, answer my question) go there instead of the
  /// document path — the document reader is the wrong tool for "اقرأ" over a
  /// viewfinder, and the AI router would classify it as exactly that.
  Future<void> Function(String transcript)? onLiveVoice;

  /// Handed to Live Assist: stop talking *and* pause its narration loop, cancelling
  /// any in-flight vision request.
  Future<void> Function()? onLiveStop;
  Future<void> Function(bool start)? onCamera;
  Future<void> Function()? onBack;
  Future<void> Function()? onVoiceSettings;
  Future<void> Function()? onCapturePage;

  /// The AI natural-language router and the executor that runs its decisions.
  /// Left null in tests and on platforms without a recogniser; the deterministic
  /// parser then handles everything, which is also the offline path.
  AiActionRouter? router;
  AiVoiceActionExecutor? executor;

  /// Fires whenever the assistant starts or stops speaking. Used to stop the app
  /// from hearing itself.
  final ValueNotifier<bool> speaking = ValueNotifier<bool>(false);

  bool enabled = true;
  bool conversationActive = false;
  bool Function(String raw, bool finalResult, bool guarded)? phoneInput;

  bool _started = false;
  int _generation = 0;
  int _turn = 0;
  DateTime? _lastCut;
  bool _cutPartial = false;
  bool _pausedForLive = false;
  int _handled = 0;
  int _tabIndex = 0;
  VoiceCommand? _lastCommand;
  VoiceAction? _lastAction;
  String? _lastTranscript;
  DateTime? _speechEndedAt;

  /// Tail of the spoken sentence still ringing in the microphone after TTS stops.
  static const Duration selfHearingTail = Duration(milliseconds: 250);

  /// Same window as the Live Assist barge-in policy: inside it, anything heard is
  /// the assistant's own voice coming back through the speaker.
  static const Duration echoGuard = Duration(milliseconds: 450);

  bool get listening => _stt.isListening;
  bool get pausedForLive => _pausedForLive;
  bool get started => _started;
  int get handledCount => _handled;
  int get tabIndex => _tabIndex;
  VoiceCommand? get lastCommand => _lastCommand;
  VoiceAction? get lastAction => _lastAction;
  String? get lastTranscript => _lastTranscript;
  String? get lastError => _stt.lastError;

  /// Opens the microphone and starts routing phrases. Safe to call repeatedly.
  Future<void> start() => _start(single: false);

  Future<void> _start({required bool single}) async {
    // Deliberately not gated on the current tab any more: Go Live keeps the same
    // recogniser, so the microphone is open the moment the tab appears.
    if ((!enabled && !single) || conversationActive) return;
    final generation = ++_generation;
    _stt.onResult = (text, isFinal) {
      if (generation == _generation) _onRecognised(text, isFinal);
    };
    _attachSpeakingWatch();
    final ready = await _stt.init();
    if (generation != _generation) return;
    if (!ready) {
      AppLogger.instance.log('voice', 'global nav unavailable: no recogniser');
      return;
    }
    if (single) {
      await _stt.listenOnce();
    } else {
      await _stt.listen();
    }
    if (generation != _generation) return;
    _started = _stt.isListening || _stt.keepAlive;
    AppLogger.instance.log('voice', 'global navigation listening (${_stt.localeId})');
  }

  /// Silences the app the moment a stop word is heard.
  ///
  /// The microphone is never closed for this: closing it during TTS is precisely
  /// what makes barge-in impossible, and the gate in [onRecognised] already keeps
  /// the app from mistaking its own voice for a request.
  Future<void> _handleUrgentStop(String transcript) async {
    ++_turn;
    final wasSpeaking = speaking.value;
    _lastCommand = VoiceCommand(type: VoiceCommandType.stop, transcript: transcript);
    final silence = _voice.stop();
    if (_tabIndex != liveTabIndex) await onDocumentStop?.call();
    if (_tabIndex == liveTabIndex && onLiveStop != null) {
      // Also pause the camera narration loop and drop the in-flight vision request,
      // or the next description arrives a second later and undoes the command.
      await onLiveStop!();
    }
    await silence;
    AppLogger.instance.log(
      'voice',
      'urgent stop handled locally${wasSpeaking ? ' (interrupted speech)' : ''}',
    );
  }

  /// Mirrors the TTS speaking flag. Attached once per [start]; the listener is
  /// idempotent because it is removed first.
  void _attachSpeakingWatch() {
    final source = ttsSpeaking;
    if (source == null) return;
    source.removeListener(_onTtsSpeakingChanged);
    source.addListener(_onTtsSpeakingChanged);
    speaking.value = source.value;
  }

  void _onTtsSpeakingChanged() {
    final now = ttsSpeaking?.value ?? false;
    speaking.value = now;
    // The instant speech ends starts the tail window; anything recognised inside
    // it is the last syllable still ringing in the microphone.
    if (!now) _speechEndedAt = DateTime.now();
  }

  /// Test seam for [onArrived]: exercises the self-hearing gate without a
  /// microphone, since that gate is the only thing standing between barge-in and
  /// the app answering its own narration.
  @visibleForTesting
  void handleRecognisedForTest(String text, {bool isFinal = true}) =>
      _onRecognised(text, isFinal);

  /// Decides whether a recognised phrase may act right now.
  ///
  /// While the assistant is speaking, or within [selfHearingTail] of it finishing,
  /// require an explicit interruption or wake phrase.
  void _onRecognised(String text, bool isFinal) {
    final now = DateTime.now();
    final recent = _speechEndedAt == null ? null : now.difference(_speechEndedAt!);
    final guarded = speaking.value || (recent != null && recent < selfHearingTail);
    if (phoneInput?.call(text, isFinal, guarded) == true) return;
    final normalized = VoiceIntentParser.normalize(text);
    if (normalized.isEmpty) return;
    final addressed = VoiceIntentParser.addressed(text);
    final urgent = VoiceIntentParser.isUrgentStop(text);
    // Delayed finals can arrive after the short acoustic tail. Ignore verbatim
    // fragments of our own output, even if a document contains a stop command.
    if (guarded && !addressed && !urgent) return;
    if (guarded || (recent != null && recent.inMilliseconds < 1200)) {
      final output = VoiceIntentParser.normalize(_voice.lastOutput);
      // Recognition may include the wake word even when only the action
      // itself occurs in a spoken list of example commands.
      final action = VoiceIntentParser.withoutWake(text);
      if (addressed && !urgent && action.isNotEmpty && ' $output '.contains(' $action ')) return;
      if (' $output '.contains(' $normalized ') && !(urgent && normalized.split(' ').length == 1)) return;
    }
    if (isFinal && urgent && executor?.onWalkingMode != null &&
        _walkingCommand(text) == false) {
      _cutPartial = false;
      unawaited(handleTranscript(text));
      return;
    }
    if (urgent || (addressed && guarded)) {
      final duplicate = _cutPartial && _lastCut != null &&
          now.difference(_lastCut!).inMilliseconds < 1800;
      _cutPartial = !isFinal;
      if (!duplicate) {
        _lastCut = now;
        _stt.noteInterruption();
        unawaited(_handleUrgentStop(text));
      }
      if (!isFinal) return;
      if (urgent) {
        if (_tabIndex == liveTabIndex && VoiceIntentParser.wantsExplanation(text)) {
          unawaited(onLiveVoice?.call('اشرح'));
        }
        return;
      }
    }
    if (!isFinal) return;
    _cutPartial = false;
    final command = addressed ? VoiceIntentParser.withoutWake(text) : text;
    if (command.isNotEmpty) unawaited(handleTranscript(command));
  }

  Future<void> stop() async {
    _generation++;
    ++_turn;
    _cutPartial = false;
    _stt.onResult = null;
    ttsSpeaking?.removeListener(_onTtsSpeakingChanged);
    _started = false;
    await _stt.stop();
    AppLogger.instance.log('voice', 'global navigation stopped');
  }

  Future<void> toggle() async {
    if (conversationActive) return;
    // A reconnect gap is part of an automatic session. A tap must stop it,
    // not immediately start another recogniser behind the user's back.
    if (listening || _stt.opening || (enabled && _stt.keepAlive)) {
      enabled = false;
      await stop();
      return;
    }
    final generation = _generation;
    await _voice.stop();
    if (generation != _generation || conversationActive) return;
    await _start(single: !enabled);
  }

  /// Called whenever the visible tab changes.
  ///
  /// Go Live owns the microphone for barge-in, so the global recogniser releases
  /// it on entry and reclaims it on exit — the user never has to do anything.
  /// Records which tab is on screen. The microphone is **not** stopped: Live Assist
  /// shares this recogniser instead of opening a second one.
  ///
  /// A second recogniser on one microphone is how Go Live ended up unable to hear
  /// anything until a session started, and how an utterance could arrive twice.
  Future<void> setScreen(int index) async {
    final was = _tabIndex;
    if (was != index) ++_turn;
    _tabIndex = index;
    _pausedForLive = index == liveTabIndex;
    if (index == liveTabIndex) {
      AppLogger.instance.log('voice', 'Go Live shares the microphone (still listening)');
    } else if (was == liveTabIndex) {
      AppLogger.instance.log('voice', 'left Go Live; the microphone never closed');
    }
    // Coming back from a state where listening was switched off entirely.
    if (enabled && _started && !_stt.isListening && !_stt.keepAlive) {
      await _stt.listen();
    }
  }

  static bool? _walkingCommand(String transcript) {
    final command = VoiceIntentParser.withoutWake(transcript);
    if (RegExp(r'^(?:شغل|افتح|فعل|ابدا) وضع المشي$').hasMatch(command) ||
        command == 'start walking mode') return true;
    if (RegExp(r'^(?:اقفل|الغ|اطفي|وقف|اوقف) وضع المشي$').hasMatch(command) ||
        command == 'stop walking mode') return false;
    return null;
  }

  /// Routes one recognised phrase. Public so the whole command surface is
  /// testable without a microphone.
  ///
  /// Order matters: interruption is local and instant, known phrases stay local so
  /// they work offline, and only genuinely natural language pays for a round trip.
  Future<void> handleTranscript(String transcript, {bool isFinal = true}) async {
    if (!isFinal) return;
    final turn = ++_turn;
    _handled++;
    _lastTranscript = transcript;

    final direct = VoiceIntentParser.withoutWake(transcript)
        .replaceFirst(RegExp(r'^(?:لو سمحت|من فضلك|ممكن) '), '');
    if (const {'اقدر اعمل ايه', 'تقدر تعمل ايه', 'الاوامر', 'الاوامر الصوتيه', 'مساعده', 'help'}.contains(direct)) {
      await _voice.announce(BaseerPrompt.help.text, force: true);
      return;
    }
    if (onBack != null && const {'ارجع', 'رجوع', 'ارجع ورا', 'ارجع خطوه', 'back', 'go back'}.contains(direct)) {
      await onBack!();
      return;
    }
    if (onVoiceSettings != null && const {'صوت المساعد', 'اعدادات الصوت', 'افتح اعدادات الصوت', 'غير الصوت'}.contains(direct)) {
      await onVoiceSettings!();
      return;
    }
    if (onCapturePage != null && const {'صور ورقه', 'صور صفحه', 'صور مستند'}.contains(direct)) {
      await onCapturePage!();
      return;
    }
    final startCamera = const {'شغل الكاميرا', 'افتح الكاميرا', 'شغل الكامره', 'افتح الكامره', 'ابدا البث', 'شغل الكاميرا المباشره', 'ابدا الوصف', 'start camera'}.contains(direct);
    if (onCamera != null && (startCamera || const {'اقفل الكاميرا', 'انهي الجلسه', 'انهي البث', 'close camera'}.contains(direct))) {
      await onCamera!(startCamera);
      return;
    }
    // Only match whole commands, never a question about walking or a negation.
    final enabled = _walkingCommand(direct);
    if (enabled != null && executor?.onWalkingMode != null) {
      await executor!.execute(VoiceAction(type: VoiceActionType.toggleWalkingMode, enabled: enabled));
      return;
    }

    // 1. Urgent interruption: never waits for a network round trip. "توقف" is the
    //    one command a blind user needs to work in milliseconds, every time.
    if (VoiceActionParser.isUrgentStop(transcript)) {
      await _handleUrgentStop(transcript);
      return;
    }

    // 2. Phrases the deterministic parser knows run locally: instant, and they
    //    keep working with no network at all.
    final command = AppVoiceParser.parse(transcript);
    _lastCommand = command;
    // In Go Live the camera owns "read / explain / describe": the document path
    // is the wrong tool for a viewfinder, and the AI router would file "اقرأ"
    // as a document action. Outside Go Live an explain phrase still reaches
    // Live Assist (see below), so "اشرح" works from any tab.
    final liveVoice = onLiveVoice;
    final inLive = _tabIndex == liveTabIndex;

    if (inLive && liveVoice != null && const {
      'وصف مختصر', 'الوصف المختصر', 'اختصر الوصف', 'وصف تفصيلي',
      'الوصف التفصيلي', 'وصف مفصل', 'وصف تفاعلي', 'الوصف التفاعلي', 'اسال بس',
    }.contains(direct)) {
      await liveVoice(direct);
      return;
    }
    if (inLive && liveVoice != null && (ObjectSearch.requestedTarget(transcript) != null ||
        ObjectSearch.cancelRequested(transcript))) {
      await liveVoice(transcript);
      return;
    }

    if (command.isNavigation) {
      await _runLocalCommand(command);
      return;
    }

    if (inLive && liveVoice != null &&
        (VoiceIntentParser.classify(transcript) == VoiceIntent.resume ||
          (command.type == VoiceCommandType.question && VoiceIntentParser.cameraQuestion(transcript)))) {
      await liveVoice(transcript);
      return;
    }
    if (AppVoiceParser.pageNumber(transcript)!=null || AppVoiceParser.prepareBook(transcript) ||
        (_tabIndex==0 && command.type==VoiceCommandType.question &&
          (VoiceIntentParser.wantsExplanation(transcript) || RegExp(r'الكتاب|المستند|الملف|الفصل|المؤلف|الصفحة|document|book|chapter').hasMatch(transcript)) &&
          contextProvider?.call().hasDocument==true)) {
      await onDocumentCommand?.call(command);
      return;
    }
    final wantsCamera =
        VoiceIntentParser.isReadRequest(transcript) ||
        VoiceIntentParser.wantsExplanation(transcript);

    if (liveVoice != null && wantsCamera) {
      // A stop phrase in the same breath still stops first: "خلاص وقف، اشرح" is
      // handled by Live Assist itself, which can stop and then explain.
      if (inLive) {
        AppLogger.instance.log('voice', 'camera request → Live Assist');
        await liveVoice(transcript);
        return;
      }
      // Explain outside Go Live: if the camera is running, explain its current
      // frame; otherwise fall through to the normal document path so "اقرأ" on a
      // PDF still reads the PDF.
      if (VoiceIntentParser.wantsExplanation(transcript)) {
        AppLogger.instance.log('voice', 'explain request → Live Assist (camera)');
        await liveVoice(transcript);
        return;
      }
    }

    // Document actions stay with the document, on every tab — including Go Live.
    if (_isLocalCommand(command.type)) {
      await _runLocalCommand(command);
      return;
    }

    // 4. Natural language: ask the AI what to do with the app.
    if (await _routeWithAi(transcript) || turn != _turn) return;

    // 5. AI unavailable (offline, no key, or unusable reply). On the camera tab the
    //    question is still answerable — from the frame — so it goes to Live Assist
    //    rather than to the document, which is probably empty.
    if (inLive && liveVoice != null) {
      AppLogger.instance.log('voice', 'AI unavailable — answering from the camera');
      await liveVoice(transcript);
      return;
    }
    AppLogger.instance.log('voice', 'AI unavailable — deterministic path');
    await onDocumentCommand?.call(command);
  }

  static bool _isLocalCommand(VoiceCommandType type) => switch (type) {
        VoiceCommandType.pickDocument ||
        VoiceCommandType.pickImage ||
        VoiceCommandType.read ||
        VoiceCommandType.summarize ||
        VoiceCommandType.nextPage ||
        VoiceCommandType.previousPage ||
        VoiceCommandType.resume ||
        VoiceCommandType.stop =>
          true,
        _ => false,
      };

  Future<void> _runLocalCommand(VoiceCommand command) async {
    if (command.isNavigation) {
      if (command.tabIndex == null && executor?.onNavigateScreen != null) {
        await executor!.onNavigateScreen!(command.type == VoiceCommandType.goSettings ? 'settings' : 'history');
        return;
      }
      _navigate(command);
      return;
    }
    if (command.type == VoiceCommandType.stop) {
      await _voice.stop();
      return;
    }

    await onDocumentCommand?.call(command);
  }

  /// Asks the AI to turn the utterance into an action and runs it.
  /// Returns false when there is nothing usable to run.
  Future<bool> _routeWithAi(String transcript) async {
    final turn = _turn;
    final router = this.router;
    final executor = this.executor;
    final context = contextProvider;
    if (router == null || executor == null || context == null) return false;

    VoiceAction? action;
    try {
      action = await router.route(transcript: transcript, context: context())
          .timeout(const Duration(seconds: 4), onTimeout: () => null);
    } on Object catch (e) {
      AppLogger.instance.log('voice', 'AI routing failed: $e');
      return false;
    }
    if (turn != _turn || action == null) return false;

    if (action.isNoop) {
      if (_tabIndex == liveTabIndex && onLiveVoice != null) return false;
      // The model decided this is not an app action: answer it as a question.
      await onDocumentCommand?.call(
        VoiceCommand(type: VoiceCommandType.question, transcript: transcript),
      );
      return true;
    }
    final ran = await executor.execute(action);
    if (ran) _lastAction = action;
    return ran;
  }

  void _navigate(VoiceCommand command) {
    _tabIndex = command.tabIndex ?? _tabIndex;
    _pausedForLive = _tabIndex == liveTabIndex;
    onNavigateTab?.call(_tabIndex);
    final announcement = ScreenAnnouncements.forTab(_tabIndex);
    unawaited(_voice.announceScreen(
      announcement.name,
      summary: announcement.summary,
      options: announcement.options,
    ));
  }

  Future<void> dispose() async {
    await stop();
    speaking.dispose();
    await _stt.dispose();
  }
}
