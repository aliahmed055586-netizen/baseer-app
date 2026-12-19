import 'dart:async';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;

import '../services/app_logger.dart';
import 'screen_announcements.dart';
import '../services/speech_service.dart';
import '../services/voice_intent.dart';
import '../services/voice_ui_service.dart';
import 'ai_action_router.dart';
import 'ai_voice_action_executor.dart';
import 'device_voice_parser.dart';
import 'voice_task.dart';
import 'voice_action.dart';
import 'voice_command.dart';

/// App-wide always-listening voice navigation.
///
/// One controller owns the microphone for the whole shell and routes recognised
/// phrases to navigation, document actions or questions. It deliberately yields
/// the microphone to Live Assist, which runs its own recogniser for barge-in —
/// two recognisers fighting over one microphone is how "voice control" ends up
/// working in neither place.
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

  /// The Live Assist tab runs its own recogniser; index must match the shell.
  static const int liveTabIndex = 2;

  /// Wired by the shell.
  void Function(int index)? onNavigateTab;

  /// Wired by the shell: document actions and free-form questions.
  Future<void> Function(VoiceCommand command)? onDocumentCommand;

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

  /// Runs a multi-step phone task ("افتح واتساب وابعت لأحمد…"). Wired by the
  /// shell to the confirmation-gated task runner.
  Future<void> Function(VoiceTask task)? onDeviceTask;

  /// A spoken yes/no question currently waiting for its answer (the task
  /// runner's send confirmation). The next final transcript resolves it
  /// instead of being routed as a command.
  Completer<bool>? _pendingConfirm;

  bool get confirmPending => _pendingConfirm != null;

  /// True for the Egyptian/English affirmations a confirmation answer uses.
  static bool affirmativeAnswer(String transcript) {
    final text = VoiceIntentParser.normalize(transcript);
    const words = {
      'ايوه', 'ايوا', 'تمام', 'موافق', 'اكيد', 'نعم', 'ابعت', 'اتصل',
      'yes', 'ok', 'okay', 'sure', 'send', 'call',
    };
    return text.split(' ').any(words.contains);
  }

  /// Asks [questionAr] aloud and waits (max 12 s) for the user's spoken
  /// answer on the same recogniser — no second microphone, no crosstalk with
  /// normal routing. Silence or "لا" means no. Used by the task runner's
  /// send/call gate; an urgent "توقف" also resolves it negatively at once.
  Future<bool> confirmAction(String questionAr) async {
    await _voice.announce(questionAr, force: true);
    if (!started) await start();
    final completer = Completer<bool>();
    final previous = _pendingConfirm;
    if (previous != null && !previous.isCompleted) previous.complete(false);
    _pendingConfirm = completer;
    try {
      return await completer.future.timeout(const Duration(seconds: 12));
    } on TimeoutException {
      return false;
    } finally {
      if (identical(_pendingConfirm, completer)) _pendingConfirm = null;
    }
  }

  /// The AI natural-language router and the executor that runs its decisions.
  /// Left null in tests and on platforms without a recogniser; the deterministic
  /// parser then handles everything, which is also the offline path.
  AiActionRouter? router;
  AiVoiceActionExecutor? executor;

  /// Fires whenever the assistant starts or stops speaking. Used to stop the app
  /// from hearing itself.
  final ValueNotifier<bool> speaking = ValueNotifier<bool>(false);

  bool enabled = true;

  bool _started = false;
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
  Future<void> start() async {
    // Deliberately not gated on the current tab any more: Go Live keeps the same
    // recogniser, so the microphone is open the moment the tab appears.
    if (!enabled) return;
    _stt.onResult = (text, isFinal) => _onRecognised(text, isFinal);
    _attachSpeakingWatch();
    final ready = await _stt.init();
    if (!ready) {
      AppLogger.instance.log('voice', 'global nav unavailable: no recogniser');
      return;
    }
    await _stt.listen();
    _started = true;
    AppLogger.instance.log('voice', 'global navigation listening (${_stt.localeId})');
  }

  /// Silences the app the moment a stop word is heard.
  ///
  /// The microphone is never closed for this: closing it during TTS is precisely
  /// what makes barge-in impossible, and the gate in [onRecognised] already keeps
  /// the app from mistaking its own voice for a request.
  Future<void> _handleUrgentStop(String transcript) async {
    // A stop word while a confirmation is pending answers it with "no" at
    // once — waiting out the timeout while talking over the user is wrong.
    final pending = _pendingConfirm;
    if (pending != null && !pending.isCompleted) pending.complete(false);
    _pendingConfirm = null;
    final wasSpeaking = speaking.value;
    _lastCommand = VoiceCommand(type: VoiceCommandType.stop, transcript: transcript);
    await _voice.stop();
    if (_tabIndex == liveTabIndex && onLiveStop != null) {
      // Also pause the camera narration loop and drop the in-flight vision request,
      // or the next description arrives a second later and undoes the command.
      await onLiveStop!();
    }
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
  /// only an urgent interruption is honoured — everything else the microphone picks
  /// up is the app's own voice, and acting on it would make the assistant answer
  /// itself. That keeps barge-in alive while closing the self-hearing loop.
  void _onRecognised(String text, bool isFinal) {
    // A stop word is acted on the instant it is heard, partial or final, before any
    // other consideration — including while the assistant is mid-sentence.
    if (VoiceActionParser.isUrgentStop(text)) {
      unawaited(_handleUrgentStop(text));
      return;
    }

    final speakingNow = speaking.value;
    final sinceSpeechEnd = _speechEndedAt == null
        ? null
        : DateTime.now().difference(_speechEndedAt!);
    final inTail = sinceSpeechEnd != null && sinceSpeechEnd < selfHearingTail;

    if (speakingNow || inTail) {
      // Not a stop word, and the assistant is (or just was) talking: that is the
      // app hearing itself, not a command.
      AppLogger.instance.log('voice', 'ignored self-hearing: "$text"');
      return;
    }

    // Only finals are acted on, or one sentence fires three or four commands.
    if (isFinal) unawaited(handleTranscript(text));
  }

  Future<void> stop() async {
    _started = false;
    await _stt.stop();
    AppLogger.instance.log('voice', 'global navigation stopped');
  }

  Future<void> toggle() async {
    if (listening) {
      enabled = false;
      await stop();
      await _voice.announce('تم إيقاف الاستماع الدائم', force: true);
      return;
    }
    enabled = true;
    await start();
    await _voice.announce('الاستماع الدائم مفعّل', force: true);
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
    _tabIndex = index;
    _pausedForLive = index == liveTabIndex;
    if (index == liveTabIndex) {
      AppLogger.instance.log('voice', 'Go Live shares the microphone (still listening)');
    } else if (was == liveTabIndex) {
      AppLogger.instance.log('voice', 'left Go Live; the microphone never closed');
    }
    // Coming back from a state where listening was switched off entirely.
    if (enabled && _started && !_stt.isListening) {
      await _stt.listen();
    }
  }

  /// Routes one recognised phrase. Public so the whole command surface is
  /// testable without a microphone.
  ///
  /// Order matters: interruption is local and instant, known phrases stay local so
  /// they work offline, and only genuinely natural language pays for a round trip.
  Future<void> handleTranscript(String transcript, {bool isFinal = true}) async {
    if (!isFinal) return;
    _handled++;
    _lastTranscript = transcript;

    // 1. Urgent interruption: never waits for a network round trip. "توقف" is the
    //    one command a blind user needs to work in milliseconds, every time.
    if (VoiceActionParser.isUrgentStop(transcript)) {
      await _handleUrgentStop(transcript);
      return;
    }

    // 1b. A confirmation is pending (task runner asking before it sends):
    //     this transcript is its answer, not a new command.
    final pendingConfirm = _pendingConfirm;
    if (pendingConfirm != null) {
      _pendingConfirm = null;
      pendingConfirm.complete(affirmativeAnswer(transcript));
      AppLogger.instance.log(
        'voice',
        'confirmation answered: "$transcript" -> ${affirmativeAnswer(transcript)}',
      );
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

    if (command.isNavigation) {
      await _runLocalCommand(command);
      return;
    }

    // 2b. Multi-step phone tasks first: "افتح واتساب وابعت لأحمد…" must run as
    //     one gated sequence, not as whichever single action a segment parses
    //     to. The parser only claims clearly multi-action utterances.
    final task = TaskVoiceParser.parse(transcript);
    final taskHandler = onDeviceTask;
    if (task != null && taskHandler != null) {
      AppLogger.instance.log('voice', 'phone task (${task.steps.length} steps)');
      await taskHandler(task);
      return;
    }

    // 3. Phone-control phrases ("افتح واتساب", "شغّل الكشاف", "اقرأ إشعاراتي")
    //    run locally through the executor before anything camera/document:
    //    "اقرأ الإشعارات" contains اقرأ, and the camera branch below would
    //    otherwise file it as "read the text in view". The parser only claims
    //    phrases that are unambiguously about the phone, so in-app routing
    //    below is untouched for everything else.
    final deviceAction = DeviceVoiceParser.parse(transcript);
    final deviceExecutor = executor;
    if (deviceAction != null && deviceExecutor != null) {
      AppLogger.instance.log('voice', 'phone control (local): $deviceAction');
      if (await deviceExecutor.execute(deviceAction)) {
        _lastAction = deviceAction;
        return;
      }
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
    if (_isLocalCommand(command.type) && command.type != VoiceCommandType.read) {
      await _runLocalCommand(command);
      return;
    }

    // 4. Natural language: ask the AI what to do with the app.
    if (await _routeWithAi(transcript)) return;

    // 5. AI unavailable (offline, no key, or unusable reply). On the camera tab the
    //    question is still answerable — from the frame — so it goes to Live Assist
    //    rather than to the document, which is probably empty.
    if (inLive && liveVoice != null) {
      AppLogger.instance.log('voice', 'AI unavailable — answering from the camera');
      await liveVoice(transcript);
      return;
    }
    AppLogger.instance.log('voice', 'AI unavailable — deterministic path for "$transcript"');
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
      _navigate(command);
      return;
    }
    if (command.type == VoiceCommandType.stop) {
      await _voice.stop();
      return;
    }
    if (command.type == VoiceCommandType.resume) {
      await _voice.announce('تم الاستمرار');
      return;
    }
    await onDocumentCommand?.call(command);
  }

  /// Asks the AI to turn the utterance into an action and runs it.
  /// Returns false when there is nothing usable to run.
  Future<bool> _routeWithAi(String transcript) async {
    final router = this.router;
    final executor = this.executor;
    final context = contextProvider;
    if (router == null || executor == null || context == null) return false;

    VoiceAction? action;
    try {
      action = await router.route(transcript: transcript, context: context());
    } on Object catch (e) {
      AppLogger.instance.log('voice', 'AI routing failed: $e');
      return false;
    }
    if (action == null) return false;

    if (action.isNoop) {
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
    speaking.dispose();
    await stop();
    await _stt.dispose();
  }
}
