import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/services/barge_in_policy.dart';
import 'package:scribe_me_app/core/voice/ai_action_router.dart';
import 'package:scribe_me_app/core/voice/ai_voice_action_executor.dart';
import 'package:scribe_me_app/core/voice/global_voice_controller.dart';
import 'package:scribe_me_app/core/voice/live_assist_bridge.dart';
import 'package:scribe_me_app/core/voice/voice_action.dart';
import 'package:scribe_me_app/core/voice/voice_command.dart';

/// Records what was said, so a confirmation that never happened is visible.
class _RecordingTts extends TtsService {
  final List<String> spoken = [];

  /// Counted separately: `VoiceUiService.announce` stops the engine before every
  /// utterance, so mixing stops into [spoken] would hide what was actually said.
  int stops = 0;

  @override
  Future<bool> speak(String text, {String? localeCode}) async {
    spoken.add(text);
    return true;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

VoiceUiService _voice(_RecordingTts tts) => VoiceUiService(tts: tts);

VoiceAppContext _context({
  bool document = true,
  int pages = 4,
  int page = 1,
  bool walking = false,
  String provider = 'auto',
}) =>
    VoiceAppContext(
      screen: 'home',
      hasDocument: document,
      pageCount: pages,
      currentPage: page,
      walkingMode: walking,
      visionProvider: provider,
    );

void main() {
  // `TtsService` builds a `FlutterTts`, which registers a method-channel handler in
  // its constructor and therefore needs the test binding first.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VoiceActionParser (the model contract)', () {
    test('parses each documented action', () {
      final cases = {
        '{"action":"navigate","screen":"settings"}': VoiceActionType.navigate,
        '{"action":"toggle_walking_mode","enabled":true}': VoiceActionType.toggleWalkingMode,
        '{"action":"set_vision_provider","provider":"nvidia"}': VoiceActionType.setVisionProvider,
        '{"action":"test_vibration"}': VoiceActionType.testVibration,
        '{"action":"upload_pdf"}': VoiceActionType.uploadPdf,
        '{"action":"upload_image"}': VoiceActionType.uploadImage,
        '{"action":"document_control","control":"nextPage"}': VoiceActionType.documentControl,
        '{"action":"summarize_document"}': VoiceActionType.summarizeDocument,
        '{"action":"ask_vision","question":"فين الباب؟"}': VoiceActionType.askVision,
        '{"action":"answer_question","question":"ايه ده؟"}': VoiceActionType.answerQuestion,
        '{"action":"none"}': VoiceActionType.none,
      };
      cases.forEach((raw, expected) {
        expect(VoiceActionParser.parse(raw)?.type, expected, reason: raw);
      });
    });

    test('strips code fences and prose the model adds anyway', () {
      const raw = 'أكيد، الأمر هو:\n```json\n{"action":"toggle_walking_mode","enabled":true}\n```\n.';
      final action = VoiceActionParser.parse(raw);
      expect(action!.type, VoiceActionType.toggleWalkingMode);
      expect(action.enabled, isTrue);
    });

    test('reads a page number given as a string or a float', () {
      expect(
        VoiceActionParser.parse('{"action":"document_control","control":"goToPage","page":"3"}')?.page,
        3,
      );
      expect(
        VoiceActionParser.parse('{"action":"document_control","control":"goToPage","page":2.0}')?.page,
        2,
      );
    });

    test('rejects an invented action instead of running it', () {
      expect(VoiceActionParser.parse('{"action":"delete_everything"}'), isNull);
      expect(VoiceActionParser.parse('{"action":"navigate","screen":"admin"}'), isNull);
      expect(VoiceActionParser.parse('{"action":"set_vision_provider","provider":"gpt5"}'), isNull);
      expect(VoiceActionParser.parse('{"action":"document_control","control":"burn"}'), isNull);
      expect(VoiceActionParser.parse('لا يوجد JSON هنا'), isNull);
      expect(VoiceActionParser.parse('{"action":"navigate"'), isNull);
    });

    test('urgent stop is recognised locally, with no model involved', () {
      for (final phrase in ['توقف', 'اسكت', 'قف', 'ستوب', 'stop', 'توقف دلوقتي']) {
        expect(VoiceActionParser.isUrgentStop(phrase), isTrue, reason: phrase);
      }
      expect(VoiceActionParser.isUrgentStop('لخصلي الملف'), isFalse);
    });

    test('the prompt carries the schema, the live context and the exact words', () {
      final prompt = AiActionRouter.buildPrompt(
        transcript: 'لخصلي الملف اللي مفتوح ده',
        context: _context(pages: 7, page: 2, walking: true, provider: 'gemini'),
      );
      expect(prompt, contains('toggle_walking_mode'));
      expect(prompt, contains('goToPage'));
      expect(prompt, contains('عدد صفحاته 7'));
      expect(prompt, contains('وضع المشي مفعّل'));
      expect(prompt, contains('gemini'));
      expect(prompt, contains('لخصلي الملف اللي مفتوح ده'));
    });
  });

  group('AiVoiceActionExecutor runs real actions', () {
    test('navigate switches screen and confirms aloud in Arabic', () async {
      final tts = _RecordingTts();
      final executor = AiVoiceActionExecutor(voice: _voice(tts));
      String? navigated;
      executor.onNavigateScreen = (screen) async => navigated = screen;

      final ran = await executor.execute(
        const VoiceAction(type: VoiceActionType.navigate, screen: 'settings'),
      );

      expect(ran, isTrue);
      expect(navigated, 'settings');
      expect(tts.spoken.single, contains('الإعدادات'));
      expect(executor.lastAction?.screen, 'settings');
    });

    test('walking mode switches to Go Live first, then toggles it', () async {
      final tts = _RecordingTts();
      final executor = AiVoiceActionExecutor(voice: _voice(tts));
      final calls = <String>[];
      executor.onNavigateScreen = (screen) async => calls.add('nav:$screen');
      executor.onWalkingMode = (enabled) async => calls.add('walking:$enabled');

      await executor.execute(
        const VoiceAction(type: VoiceActionType.toggleWalkingMode, enabled: true),
      );

      // Order matters: activating Walking Mode from the Home tab has to bring the
      // camera screen up, or the user enables a mode they cannot see.
      expect(calls, ['nav:live', 'walking:true']);
    });

    test('provider change reaches the app, vibration test fires the pulse', () async {
      final tts = _RecordingTts();
      final executor = AiVoiceActionExecutor(voice: _voice(tts));
      String? provider;
      var pulses = 0;
      executor.onSetProvider = (value) async => provider = value;
      executor.onTestVibration = () async => pulses++;

      await executor.execute(
        const VoiceAction(type: VoiceActionType.setVisionProvider, provider: 'nvidia'),
      );
      await executor.execute(const VoiceAction(type: VoiceActionType.testVibration));

      expect(provider, 'nvidia');
      expect(tts.spoken.first, contains('NVIDIA'));
      expect(pulses, 1);
      expect(tts.spoken.last, contains('اهتزاز'));
    });

    test('document control passes the spoken page number through', () async {
      final executor = AiVoiceActionExecutor(voice: _voice(_RecordingTts()));
      final calls = <String>[];
      executor.onDocumentControl = (c, p) async => calls.add('$c:$p');

      await executor.execute(
        const VoiceAction(
          type: VoiceActionType.documentControl,
          control: 'goToPage',
          page: 3,
        ),
      );
      await executor.execute(
        const VoiceAction(type: VoiceActionType.documentControl, control: 'read'),
      );

      expect(calls, ['goToPage:3', 'read:null']);
    });

    test('upload, summarize and question actions reach their handlers', () async {
      final executor = AiVoiceActionExecutor(voice: _voice(_RecordingTts()));
      final seen = <String>[];
      executor.onPick = ({required bool image}) async => seen.add(image ? 'image' : 'pdf');
      executor.onSummarize = () async => seen.add('summarize');
      executor.onAnswerQuestion = (q) async => seen.add('answer:$q');
      executor.onAskVision = (q) async => seen.add('vision:$q');
      executor.onNavigateScreen = (s) async => seen.add('nav:$s');

      await executor.execute(const VoiceAction(type: VoiceActionType.uploadPdf));
      await executor.execute(const VoiceAction(type: VoiceActionType.uploadImage));
      await executor.execute(const VoiceAction(type: VoiceActionType.summarizeDocument));
      await executor.execute(
        const VoiceAction(type: VoiceActionType.answerQuestion, question: 'امتى الاجتماع؟'),
      );
      await executor.execute(
        const VoiceAction(type: VoiceActionType.askVision, question: 'فين الباب؟'),
      );

      expect(seen, [
        'pdf',
        'image',
        'summarize',
        'answer:امتى الاجتماع؟',
        'nav:live',
        'vision:فين الباب؟',
      ]);
    });

    test('a "none" action does nothing at all', () async {
      final tts = _RecordingTts();
      final executor = AiVoiceActionExecutor(voice: _voice(tts));
      var touched = false;
      executor.onNavigateScreen = (_) async => touched = true;

      final ran = await executor.execute(const VoiceAction(type: VoiceActionType.none));

      expect(ran, isFalse);
      expect(touched, isFalse);
      expect(tts.spoken, isEmpty);
    });
  });

  group('GlobalVoiceController: local fast paths and AI routing', () {
    late _RecordingTts tts;
    late VoiceUiService voice;
    late GlobalVoiceController controller;
    late SpeechService stt;

    setUp(() {
      tts = _RecordingTts();
      voice = _voice(tts);
      stt = SpeechService();
      controller = GlobalVoiceController(stt: stt, voice: voice);
    });

    test('an urgent stop is handled with no network and no context', () async {
      final executor = AiVoiceActionExecutor(voice: voice);
      controller.executor = executor;
      // No router and no contextProvider: if this needed the AI it would fail.
      await controller.handleTranscript('توقف');
      expect(tts.stops, 1, reason: 'the fast path must cut speech off');
      expect(controller.lastCommand?.type, VoiceCommandType.stop);
    });

    test('direct walking commands bypass AI and keep the mic router local', () async {
      final executor = AiVoiceActionExecutor(voice: voice);
      final seen = <String>[];
      executor.onWalkingMode = (enabled) async => seen.add('walking:$enabled');
      executor.onNavigateScreen = (screen) async => seen.add('nav:$screen');
      controller.executor = executor;
      await controller.handleTranscript('يا بصير، شغّل وضع المشي');
      await controller.handleTranscript('اقفل وضع المشي');
      expect(seen, ['nav:live', 'walking:true', 'walking:false']);
    });

    test('a natural request is routed to the AI and its action is executed', () async {
      final executor = AiVoiceActionExecutor(voice: voice);
      final seen = <String>[];
      executor.onWalkingMode = (enabled) async => seen.add('walking:$enabled');
      executor.onNavigateScreen = (s) async => seen.add('nav:$s');
      controller.executor = executor;
      controller.contextProvider = _context;
      controller.router = _ScriptedRouter(
        '{"action":"toggle_walking_mode","enabled":true}',
      );

      await controller.handleTranscript('عاوز أشغل وضع المشي دلوقتي');

      expect(seen, ['nav:live', 'walking:true']);
      expect(controller.lastAction?.type, VoiceActionType.toggleWalkingMode);
    });

    test('the same phrase does nothing app-changing without the AI', () async {
      final executor = AiVoiceActionExecutor(voice: voice);
      final seen = <String>[];
      executor.onWalkingMode = (enabled) async => seen.add('walking:$enabled');
      controller.executor = executor;
      controller.contextProvider = _context;
      // No router: this is exactly the pre-upgrade state, and it is why the app
      // needed an AI router — the phrase falls through to the question path.
      VoiceCommand? forwarded;
      controller.onDocumentCommand = (command) async => forwarded = command;

      await controller.handleTranscript('عاوز أشغل وضع المشي دلوقتي');

      expect(seen, isEmpty);
      expect(forwarded?.type, VoiceCommandType.question);
    });

    test('a known phrase never pays for a round trip', () async {
      final executor = AiVoiceActionExecutor(voice: voice);
      controller.executor = executor;
      controller.contextProvider = _context;
      final router = _ScriptedRouter('{"action":"test_vibration"}');
      controller.router = router;
      var tab = -1;
      controller.onNavigateTab = (index) => tab = index;

      await controller.handleTranscript('روح الرئيسية');

      expect(tab, 0);
      expect(router.calls, 0, reason: 'known phrases must stay local');
    });

    test('a document question still works with the AI offline', () async {
      final executor = AiVoiceActionExecutor(voice: voice);
      controller.executor = executor;
      controller.contextProvider = _context;
      controller.router = _ScriptedRouter(null); // AI unreachable
      VoiceCommand? forwarded;
      controller.onDocumentCommand = (command) async => forwarded = command;

      await controller.handleTranscript('امتى الاجتماع في الملف ده؟');

      expect(forwarded?.type, VoiceCommandType.question);
      expect(forwarded?.transcript, 'امتى الاجتماع في الملف ده؟');
    });

    test('what the assistant hears of itself is ignored, barge-in is not', () async {
      final executor = AiVoiceActionExecutor(voice: voice);
      final seen = <String>[];
      executor.onWalkingMode = (enabled) async => seen.add('walking');
      controller.executor = executor;
      controller.contextProvider = _context;
      final router = _ScriptedRouter('{"action":"toggle_walking_mode","enabled":true}');
      controller.router = router;

      controller.speaking.value = true;
      controller.handleRecognisedForTest('عاوز أشغل وضع المشي', isFinal: true);
      expect(router.calls, 0, reason: 'own voice must not be acted on');
      expect(seen, isEmpty);

      controller.handleRecognisedForTest('توقف', isFinal: true);
      expect(tts.stops, greaterThan(0), reason: 'barge-in must survive');
    });
  });

  group('LiveAssistBridge', () {
    test('reports attachment and forwards walking state', () async {
      final bridge = LiveAssistBridge();
      expect(bridge.attached, isFalse);

      final states = <bool>[];
      bridge.attach(
        walkingMode: (enabled) async => states.add(enabled),
        askVision: (q) async => states.add(q.isNotEmpty),
        walkingModeActive: () => states.isNotEmpty,
      );

      expect(bridge.attached, isTrue);
      await bridge.walkingMode!(true);
      await bridge.askVision!('فين الباب؟');
      expect(states, [true, true]);
      expect(bridge.walkingModeActive!(), isTrue);
    });
  });

  group('BargeInPolicy is still the echo guard', () {
    test('short noise and early words are not interruptions', () {
      expect(
        BargeInPolicy.shouldInterrupt(
            transcript: 'ا', speaking: true,
            sinceSpeechStart: const Duration(seconds: 2)),
        isFalse,
      );
      expect(
        BargeInPolicy.shouldInterrupt(
            transcript: 'توقف', speaking: true,
            sinceSpeechStart: const Duration(milliseconds: 100)),
        isFalse,
        reason: 'inside the 450 ms window it is the app hearing itself',
      );
      expect(
        BargeInPolicy.shouldInterrupt(
            transcript: 'توقف', speaking: true,
            sinceSpeechStart: const Duration(seconds: 1)),
        isTrue,
      );
      expect(
        BargeInPolicy.shouldInterrupt(
            transcript: 'توقف', speaking: false, sinceSpeechStart: null),
        isFalse,
        reason: 'nothing to interrupt',
      );
      expect(BargeInPolicy.echoGuard, const Duration(milliseconds: 450));
      expect(BargeInPolicy.resumeListeningDelay, const Duration(milliseconds: 250));
    });
  });

  group('locale priority', () {
    test('Egyptian Arabic comes before Saudi, and both before generic ar', () {
      expect(SpeechService.preferredLocales.first, 'ar_EG');
      expect(SpeechService.preferredLocales, contains('ar_SA'));
    });
  });

  group('vision preference drives the text path', () {
    test('on-device-only never calls the network', () async {
      final vision = VisionService();
      vision.setPreference(VisionProviderPreference.onDevice);
      expect(await vision.completeText('أي نص', maxTokens: 10), isNull);
    });

    test('the summarise prompt is Egyptian Arabic and forbids invention', () {
      expect(VisionService.summarizePromptAr, contains('لخّص'));
      expect(VisionService.summarizePromptAr, contains('العامية المصرية'));
      expect(VisionService.summarizePromptAr, contains('ما تضِفش'),
          reason: 'invention is still forbidden, now in the register users talk in');
    });
  });
}

/// A router stub that returns a fixed reply and counts its calls, so tests can
/// assert *whether* the network path was used, not just what came back.
class _ScriptedRouter extends AiActionRouter {
  _ScriptedRouter(this._reply) : super(vision: VisionService());

  final String? _reply;
  int calls = 0;

  @override
  Future<VoiceAction?> route({
    required String transcript,
    required VoiceAppContext context,
  }) async {
    calls++;
    if (_reply == null) return null;
    return VoiceActionParser.parse(_reply);
  }
}
