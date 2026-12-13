import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/pdf_raster_service.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/tts_voice_selector.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/voice_intent.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/voice/ai_action_router.dart';
import 'package:scribe_me_app/core/voice/global_voice_controller.dart';
import 'package:scribe_me_app/core/voice/voice_action.dart';
import 'package:scribe_me_app/core/voice/voice_command.dart';

/// A recogniser with no plugin behind it: records listen/stop and reports the state
/// the production code reads (`isListening`).
class _FakeSpeech extends SpeechService {
  int listens = 0;
  int stops = 0;
  bool _open = false;

  @override
  bool get isListening => _open;

  @override
  Future<bool> init({String preferred = 'ar_EG'}) async => true;

  @override
  Future<void> listen({Duration? forDuration, Duration? pauseFor}) async {
    listens++;
    _open = true;
  }

  @override
  Future<void> stop() async {
    stops++;
    _open = false;
  }
}

class _RecordingTts extends TtsService {
  String output = '';
  @override
  String get lastOutput => output;
  final List<String> spoken = [];
  int stops = 0;

  @override
  Future<bool> speak(String text, {String? localeCode}) async {
    spoken.add(text);
    return true;
  }

  @override
  Future<void> stop() async => stops++;
}

/// Counts calls so a test can assert *whether* the network path was used.
class _CountingRouter extends AiActionRouter {
  _CountingRouter() : super(vision: VisionService());
  int calls = 0;

  @override
  Future<VoiceAction?> route({
    required String transcript,
    required VoiceAppContext context,
  }) async {
    calls++;
    return null;
  }
}

VoiceAppContext _context() => const VoiceAppContext(
      screen: 'live',
      hasDocument: false,
      pageCount: 0,
      currentPage: 0,
      walkingMode: false,
      visionProvider: 'auto',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('stop words (partials included)', () {
    test('every colloquial stop word is recognised', () {
      for (final phrase in [
        'اقف', 'أقف', 'اقف دلوقتي', 'وقّف', 'وقف', 'توقف', 'قف', 'اسكت', 'بس',
        'خلاص', 'كفايه', 'كفاية', 'هدوء', 'ستوب', 'صمت', 'stop', 'quiet', 'pause',
        'please stop', 'من فضلك اسكت', 'STOP',
      ]) {
        expect(VoiceIntentParser.isUrgentStop(phrase), isTrue, reason: phrase);
        expect(VoiceActionParser.isUrgentStop(phrase), isTrue, reason: phrase);
      }
    });

    test('normalisation folds hamza, ta-marbuta and tashkeel', () {
      expect(VoiceIntentParser.normalize('أقِف'), VoiceIntentParser.normalize('اقف'));
      expect(VoiceIntentParser.isUrgentStop('أوقِف'), isTrue);
      expect(VoiceIntentParser.isUrgentStop('كِفايه'), isTrue);
    });

    test('ordinary speech that merely contains those letters is not a stop', () {
      for (final phrase in [
        'اقرالي العنوان بس من غير التفاصيل',
        'البستان جميل', // contains "بس"
        'وقفنا في الشارع', // "وقف" is a prefix of a different word
        'الأقفال مكسورة',
        'اقرأ لي النص', // a read request, not a stop
        'ممكن تشرحلي؟',
      ]) {
        expect(VoiceIntentParser.isUrgentStop(phrase), isFalse, reason: phrase);
      }
    });
  });

  group('Go Live microphone', () {
    late _FakeSpeech stt;
    late _RecordingTts tts;
    late GlobalVoiceController controller;

    setUp(() async {
      stt = _FakeSpeech();
      tts = _RecordingTts();
      controller = GlobalVoiceController(stt: stt, voice: VoiceUiService(tts: tts));
      await controller.start();
    });

    test('entering Go Live does not close the microphone', () async {
      expect(stt.listens, 1);

      await controller.setScreen(GlobalVoiceController.liveTabIndex);

      expect(stt.stops, 0, reason: 'the recogniser must stay open in Go Live');
      expect(controller.pausedForLive, isTrue);
      expect(controller.listening, isTrue);
    });

    test('leaving Go Live leaves exactly one recogniser running', () async {
      await controller.setScreen(GlobalVoiceController.liveTabIndex);
      await controller.setScreen(0);

      expect(stt.stops, 0);
      expect(stt.listens, 1, reason: 'no second recogniser was ever opened');
    });
  });

  group('barge-in: a partial stop word silences the app', () {
    late _FakeSpeech stt;
    late _RecordingTts tts;
    late GlobalVoiceController controller;
    var liveStops = 0;

    setUp(() async {
      liveStops = 0;
      stt = _FakeSpeech();
      tts = _RecordingTts();
      controller = GlobalVoiceController(stt: stt, voice: VoiceUiService(tts: tts));
      await controller.start();
      await controller.setScreen(GlobalVoiceController.liveTabIndex);
      controller.onLiveStop = () async => liveStops++;
    });

    test('"اقف" heard mid-sentence as a partial stops the speech at once', () async {
      controller.speaking.value = true;

      controller.handleRecognisedForTest('اقف', isFinal: false);
      await pumpEventQueue();

      expect(tts.stops, 1, reason: 'the stop must not wait for a final result');
      expect(liveStops, 1, reason: 'Go Live narration must pause too');
    });

    test('a partial interruption followed by its final pauses only once', () async {
      liveStops = 0;
      controller.speaking.value = true;
      controller.handleRecognisedForTest('استنى', isFinal: false);
      controller.handleRecognisedForTest('استنى يا بصير');
      await pumpEventQueue();
      expect(tts.stops, 1);
      expect(liveStops, 1);
    });

    test('a spoken document containing stop must not interrupt itself', () async {
      tts.output = 'الرسالة بتقول لو سمحت وقف هنا';
      controller.speaking.value = true;
      controller.handleRecognisedForTest('وقف هنا', isFinal: false);
      controller.handleRecognisedForTest(tts.output);
      await pumpEventQueue();
      expect(tts.stops, 0);
    });

    test('wake phrase interrupts, then routes the final camera request once', () async {
      final requests = <String>[];
      controller.onLiveVoice = (text) async => requests.add(text);
      controller.speaking.value = true;
      controller.handleRecognisedForTest('يا بصير', isFinal: false);
      controller.handleRecognisedForTest('يا بصير اقراهولي');
      await pumpEventQueue();
      expect(tts.stops, 1);
      expect(requests, ['اقراهولي']);
    });

    test('a non-stop partial while speaking is treated as self-hearing', () async {
      controller.speaking.value = true;
      final router = _CountingRouter();
      controller.router = router;
      controller.contextProvider = _context;
      controller.executor = null;

      controller.handleRecognisedForTest('ايه ده قدامي', isFinal: false);
      await pumpEventQueue();

      expect(tts.stops, 0);
      expect(router.calls, 0, reason: 'partials are never commands');
    });

    test('within the tail after speech, only a stop word is acted on', () {
      controller.speaking.value = true;
      controller.speaking.value = false; // speech just ended → tail window opens

      controller.handleRecognisedForTest('شغل وضع المشي', isFinal: true);
      expect(tts.stops, 0, reason: 'the tail is the assistant\'s own voice');

      controller.handleRecognisedForTest('توقف', isFinal: true);
      expect(tts.stops, 1);
    });

    test('a stop word works even when nothing is being said', () async {
      controller.handleRecognisedForTest('اسكت', isFinal: true);
      await pumpEventQueue();
      expect(tts.stops, 1);
    });
  });

  group('Go Live commands reach the camera, not the document', () {
    late _RecordingTts tts;
    late GlobalVoiceController controller;
    late List<String> liveVoice;
    late List<VoiceCommand> documentCommands;
    late _CountingRouter router;

    setUp(() async {
      tts = _RecordingTts();
      controller = GlobalVoiceController(stt: _FakeSpeech(), voice: VoiceUiService(tts: tts));
      await controller.start();
      await controller.setScreen(GlobalVoiceController.liveTabIndex);
      liveVoice = [];
      documentCommands = [];
      router = _CountingRouter();
      // Assigned one per statement: a cascade of `..field = () async => …` makes the
      // arrow body the cascade target and does not compile.
      controller.onLiveVoice = (transcript) async {
        liveVoice.add(transcript);
      };
      controller.onDocumentCommand = (command) async {
        documentCommands.add(command);
      };
      controller.contextProvider = _context;
      controller.router = router;
    });

    test('object search and cancellation bypass the conversational router', () async {
      for (final phrase in ['فين الكرسي؟','دورلي على الباب','الغي البحث']) {
        await controller.handleTranscript(phrase);
        expect(liveVoice.last, phrase);
      }
      expect(router.calls, 0);
      expect(documentCommands, isEmpty);
    });

    test('"اقرأ" goes to the camera', () async {
      await controller.handleTranscript('اقرأ');

      expect(liveVoice, ['اقرأ']);
      expect(documentCommands, isEmpty, reason: 'the document reader is the wrong tool');
      expect(router.calls, 0, reason: 'no model round trip for a read command');
    });

    test('every read phrasing is routed the same way', () async {
      for (final phrase in ['اقرا', 'اقرالي', 'اقرأ النص', 'مكتوب ايه', 'read']) {
        liveVoice.clear();
        await controller.handleTranscript(phrase);
        expect(liveVoice, [phrase], reason: phrase);
      }
    });

    test('a free-form question with the AI offline is answered from the camera', () async {
      await controller.handleTranscript('فيه ايه قدامي؟');

      expect(liveVoice, ['فيه ايه قدامي؟']);
      expect(documentCommands, isEmpty);
    });

    test('navigation still works from inside Go Live', () async {
      var tab = -1;
      controller.onNavigateTab = (index) => tab = index;

      await controller.handleTranscript('روح الرئيسية');

      expect(tab, 0, reason: 'a user must be able to leave Go Live by voice');
      expect(liveVoice, isEmpty);
    });

    test('page commands still steer the document while the camera is up', () async {
      await controller.handleTranscript('الصفحة التالية');

      expect(documentCommands.single.type, VoiceCommandType.nextPage);
      expect(liveVoice, isEmpty);
    });

    test('off Go Live, a read command is a document read again', () async {
      await controller.setScreen(0);

      await controller.handleTranscript('اقرأ');

      expect(liveVoice, isEmpty);
      expect(documentCommands.single.type, VoiceCommandType.read);
    });
  });
  group('Egyptian Arabic is the voice of the app', () {
    test('an Egyptian voice wins over other Arabic voices', () {
      final choice = TtsVoiceSelector.pick(
        const [
          {'name': 'ar-sa-x-sau-local', 'locale': 'ar-SA'},
          {'name': 'ar-eg-x-egn-local', 'locale': 'ar-EG'},
          {'name': 'en-us-x-sfg-local', 'locale': 'en-US'},
        ],
        const ['en-US', 'ar-SA', 'ar-EG'],
      );

      expect(choice, isNotNull);
      expect(choice!.localeId.toLowerCase(), 'ar-eg');
      expect(choice.voiceName, 'ar-eg-x-egn-local');
    });

    test('a Google Egyptian voice beats a plain ar-EG entry', () {
      final choice = TtsVoiceSelector.pick(
        const [
          {'name': 'generic', 'locale': 'ar-EG'},
          {'name': 'ar-eg-x-egn-network', 'locale': 'ar-EG'},
        ],
        const ['ar-EG'],
      );

      expect(choice!.voiceName, 'ar-eg-x-egn-network',
          reason: 'the network/named voice is the better one');
    });

    test('falls back to Saudi, then to any Arabic, then gives up honestly', () {
      final saudi = TtsVoiceSelector.pick(
        const [
          {'name': 'ar-sa-x-sau-local', 'locale': 'ar-SA'},
          {'name': 'en-gb-x-gbb-local', 'locale': 'en-GB'},
        ],
        const ['ar-SA', 'en-GB'],
      );
      expect(saudi!.localeId.toLowerCase(), 'ar-sa');

      final anyArabic = TtsVoiceSelector.pick(
        const [
          {'name': 'ar-ma-x-mam-local', 'locale': 'ar-MA'},
        ],
        const ['ar-MA'],
      );
      expect(anyArabic!.localeId.toLowerCase(), 'ar-ma');

      final none = TtsVoiceSelector.pick(
        const [
          {'name': 'en-us-x-sfg-local', 'locale': 'en-US'},
        ],
        const ['en-US'],
      );
      expect(none, isNull, reason: 'no Arabic voice must be reported, not faked');
    });

    test('a bare "ar" request resolves to the chosen dialect', () {
      expect(TtsVoiceSelector.normaliseRequest('ar', 'ar-EG'), 'ar-EG');
      expect(TtsVoiceSelector.normaliseRequest('', 'ar-EG'), 'ar-EG');
      expect(TtsVoiceSelector.normaliseRequest('en', 'ar-EG'), 'en');
      expect(TtsVoiceSelector.normaliseRequest('ar', null), 'ar-EG',
          reason: 'Egyptian is the default even before the device is queried');
    });

    test('the rate is tuned for Egyptian, and pitch is left alone', () {
      expect(TtsService.arabicRate, lessThan(TtsService.defaultRate));
      expect(TtsService.pitch, 1.0,
          reason: 'a shifted pitch is what makes Arabic sound synthetic');
    });
  });

  group('prompts ask for Egyptian colloquial', () {
    test('the Go Live scene prompt', () {
      expect(VisionService.geminiPromptAr, contains('العامية المصرية'));
      expect(VisionService.geminiPromptAr, contains('قدامك كرسي'),
          reason: 'an example is what actually sets the register');
    });

    test('the walking-mode prompt keeps the proximity tag and goes colloquial', () {
      expect(VisionService.geminiWalkingPromptAr, contains('[PROXIMITY: CLOSE]'));
      expect(VisionService.geminiWalkingPromptAr, contains('العامية المصرية'));
      expect(VisionService.geminiWalkingPromptAr, contains('سلمة'),
          reason: 'stairs are the hazard this mode exists for');
    });

    test('the read/OCR prompt reads the text, then says what it is', () {
      expect(VisionService.ocrPromptAr, contains('العامية المصرية'));
      expect(VisionService.ocrPromptAr, contains('الورقة اللي قدامك'));
    });

    test('the summarize and document prompts', () {
      expect(VisionService.summarizePromptAr, contains('العامية المصرية'));
      expect(VisionService.documentPromptAr, contains('العامية المصرية'));
    });
  });

  group('"لخّص" is a local command, not a round trip', () {
    test('every Egyptian summarize phrasing is understood', () {
      for (final phrase in [
        'لخص', 'لخّص', 'لخصلي', 'لخصلي الملف', 'لخص الملف', 'لخص المستند',
        'ملخص', 'قولي الملخص', 'تلخيص', 'summarize', 'summary',
      ]) {
        expect(AppVoiceParser.parse(phrase).type, VoiceCommandType.summarize,
            reason: phrase);
      }
    });

    test('reading phrasings are still read commands', () {
      for (final phrase in ['اقرأ', 'اقرا', 'اقرالي', 'اقرأ الملف', 'ابدأ القراءة']) {
        expect(AppVoiceParser.parse(phrase).type, VoiceCommandType.read, reason: phrase);
      }
    });

    test('the controller runs it locally, with the AI router untouched', () async {
      final tts = _RecordingTts();
      final controller = GlobalVoiceController(
        stt: _FakeSpeech(),
        voice: VoiceUiService(tts: tts),
      );
      addTearDown(controller.dispose);
      await controller.start();

      final commands = <VoiceCommand>[];
      final router = _CountingRouter();
      controller.onDocumentCommand = (command) async => commands.add(command);
      controller.contextProvider = _context;
      controller.router = router;

      await controller.handleTranscript('لخصلي الملف');

      expect(commands.single.type, VoiceCommandType.summarize);
      expect(router.calls, 0, reason: 'a local phrase must not wait on the model');
    });
  });

  group('broken Arabic in PDFs is rejected, not read aloud as garbage', () {
    test('private-use glyphs and replacement characters trip the sanity check', () {
      // A broken font encoding: the text looks present, and is unreadable.
      final broken = 'تقرير شهري \uE001\uE002\uE003\uE004\uFFFD \uE005\uE006';
      expect(PdfTextSanity.problem(broken), isNotNull);
      expect(PdfTextSanity.brokenRatio(broken), greaterThan(0.02));
    });

    test('clean Arabic still passes', () {
      const good = 'التقرير الشهري: ارتفعت الإيرادات بنسبة اثني عشر بالمئة هذا الشهر.';
      expect(PdfTextSanity.problem(good), isNull);
      expect(PdfTextSanity.brokenRatio(good), 0);
    });
  });
}
