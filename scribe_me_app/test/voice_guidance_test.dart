import 'package:dio/dio.dart' show CancelToken;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:scribe_me_app/core/di/backend_resolver.dart';
import 'package:scribe_me_app/core/di/injector.dart';
import 'package:scribe_me_app/core/models/document_models.dart';
import 'package:scribe_me_app/core/services/document_extraction_service.dart';
import 'package:scribe_me_app/core/services/pdf_raster_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/storage/hive_service.dart';
import 'package:scribe_me_app/core/storage/prefs_service.dart';
import 'package:scribe_me_app/core/voice/global_voice_controller.dart';
import 'package:scribe_me_app/core/voice/screen_announcements.dart';
import 'package:scribe_me_app/core/voice/voice_command.dart';
import 'package:scribe_me_app/core/widgets/accessible_control.dart';
import 'package:scribe_me_app/data/mock/mock_backend.dart';
import 'package:scribe_me_app/data/repositories/document_repository.dart';
import 'package:scribe_me_app/feature/home/presentation/cubit/scan_cubit.dart';

/// Records what the app tried to say, and how it interrupted.
class _RecordingTts extends TtsService {
  final List<String> spoken = [];

  /// The locale each utterance was requested in — the evidence that the app speaks
  /// Arabic even on a device whose default is English.
  final List<String?> locales = [];
  int stops = 0;

  @override
  Future<bool> speak(String text, {String? localeCode}) async {
    spoken.add(text);
    locales.add(localeCode);
    return true;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

/// A recogniser that never touches a platform channel, so the controller's
/// start/stop logic can be asserted without a microphone.
class _FakeSpeech extends SpeechService {
  bool started = false;
  int listens = 0;
  int stops = 0;

  /// The real service tracks this privately inside its own `listen()`; the fake
  /// has to report it too, or the arbitration assertions read a stale field.
  @override
  bool get isListening => started;

  @override
  Future<bool> init({String preferred = 'ar_SA'}) async => true;

  @override
  Future<void> listen({Duration? forDuration, Duration? pauseFor}) async {
    listens++;
    started = true;
  }

  @override
  Future<void> stop() async {
    stops++;
    started = false;
  }
}

class _FakeExtraction extends DocumentExtractionService {
  /// Real (unused) collaborators rather than nulls: the constructor assigns them
  /// to non-nullable fields, and every method that would use them is overridden.
  _FakeExtraction() : super(PdfRasterService(), VisionService());

  /// The Egyptian summary the vision model would return, canned.
  static const String cannedSummary =
      'الملف ده تقرير شهري، الإيرادات زادت 12%، والمواعيد كلها في آخر الشهر.';

  @override
  Future<String?> analyzeBook(String text,String? question,CancelToken token) async => cannedSummary;

  @override
  Future<ExtractionOutcome> extract({
    required String filePath,
    required String backendText,
    void Function(int done, int total)? onProgress,
  }) async =>
      const ExtractionOutcome(
        text: 'التقرير الشهري: ارتفعت الإيرادات بنسبة اثني عشر بالمئة.',
        method: ExtractionMethod.visionOcr,
        pageCount: 2,
        pageTexts: ['صفحة أولى', 'صفحة ثانية'],
      );
}

Directory _scratch() {
  for (final key in const ['TMPDIR', 'TEMP', 'TMP']) {
    final value = Platform.environment[key];
    if (value == null) continue;
    var normalised = value.replaceAll(r'\', '/');
    final msys = RegExp(r'^/([a-zA-Z])/').firstMatch(normalised);
    if (msys != null) {
      normalised = '${msys.group(1)!.toUpperCase()}:${normalised.substring(2)}';
    }
    if (normalised.startsWith(RegExp(r'[D-E]:'))) return Directory(normalised);
  }
  return Directory('D:/hermes/cache/scratch/scribeme_tests');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('spoken UI layer', () {
    test('screen reader suppresses duplicate prompts but not explicit reading', () async {
      final tts = _RecordingTts();
      final voice = VoiceUiService(tts: tts)..screenReader = true;
      await voice.announceControl('إيقاف');
      await voice.announceScreen('الرئيسية');
      await voice.announceOptions(['التالي']);
      expect(tts.spoken, isEmpty);
      expect(tts.stops, 0);
      await voice.announce('محتوى الصفحة', force: true);
      expect(tts.spoken, ['محتوى الصفحة']);
    });
    test('speaks in Arabic and cuts off the previous announcement', () async {
      final tts = _RecordingTts();
      final voice = VoiceUiService(tts: tts);

      await voice.announce('الرئيسية');
      await voice.announce('الإعدادات');

      expect(tts.locales, everyElement('ar'));
      expect(tts.spoken, ['الرئيسية', 'الإعدادات']);
      expect(tts.stops, greaterThanOrEqualTo(1),
          reason: 'a new announcement must interrupt the previous one');
      expect(voice.interruptionCount, 2);
    });

    test('a control speaks its name, role and state', () async {
      final tts = _RecordingTts();
      final voice = VoiceUiService(tts: tts);

      await voice.announceControl('وضع المشي', role: 'مفتاح', toggled: true);
      expect(tts.spoken.single, contains('وضع المشي'));
      expect(tts.spoken.single, contains('مفتاح'));
      expect(tts.spoken.single, contains('مفعّل'));

      await voice.announceControl('تنبيهات الاهتزاز', role: 'مفتاح', toggled: false);
      expect(tts.spoken.last, contains('غير مفعّل'));
    });

    test('a disabled layer stays silent, but an explicit confirmation is heard',
        () async {
      final tts = _RecordingTts();
      final voice = VoiceUiService(tts: tts)..enabled = false;

      await voice.announce('لن تُسمع');
      expect(tts.spoken, isEmpty);

      await voice.announce('تم إيقاف النطق التلقائي', force: true);
      expect(tts.spoken, ['تم إيقاف النطق التلقائي']);
    });

    test('a screen announcement lists its options', () async {
      final tts = _RecordingTts();
      final voice = VoiceUiService(tts: tts);

      await voice.announceOptions(
        const ['اقرأ المستند', 'التلخيص'],
        heading: 'الملف اتحمل خلاص.',
      );

      final spoken = tts.spoken.single;
      expect(spoken, contains('الملف اتحمل خلاص'));
      expect(spoken, contains('الخيارات المتاحة'));
      expect(spoken, contains('التلخيص'));
    });
  });

  group('screen announcements cover the app', () {
    test('every route in the app has something to say', () {
      const routes = [
        '/login', '/SignUpScreen', '/sessionRecovery', '/onboarding', '/navBar',
        '/fileHistory', '/settings', '/people', '/guidedCamera', '/glassesSetup',
        '/contactUs', '/aboutUs', '/console', '/subscribation', '/profile',
      ];
      for (final route in routes) {
        final announcement = ScreenAnnouncements.forRoute(route);
        expect(announcement, isNotNull, reason: '$route has no announcement');
        expect(announcement!.name.trim(), isNotEmpty);
      }
    });

    test('the four tabs each announce a name and their options', () {
      expect(ScreenAnnouncements.tabs, hasLength(4));
      for (var i = 0; i < 4; i++) {
        final tab = ScreenAnnouncements.forTab(i);
        expect(tab.name.trim(), isNotEmpty);
        expect(tab.options, isNotEmpty, reason: 'tab $i lists no actions');
      }
    });

    test('an unknown route is simply not announced (no crash)', () {
      expect(ScreenAnnouncements.forRoute('/nope'), isNull);
      expect(ScreenAnnouncements.forRoute(null), isNull);
    });
  });

  group('voice commands', () {
    test('navigation phrases map to tabs, longest phrase wins the ambiguity', () {
      expect(AppVoiceParser.parse('روح الرئيسية').type, VoiceCommandType.goHome);
      expect(AppVoiceParser.parse('افتح الهوم').tabIndex, 0);
      expect(AppVoiceParser.parse('جو لايف').type, VoiceCommandType.goLive);
      expect(AppVoiceParser.parse('جو لايف').tabIndex, 2);
      // "افتح الكاميرا" means scan, "افتح الكاميرا المباشرة" means live: the more
      // specific phrase must win or live assist is unreachable by voice.
      expect(AppVoiceParser.parse('افتح الكاميرا').type, VoiceCommandType.goScan);
      expect(AppVoiceParser.parse('افتح الكاميرا المباشرة').type, VoiceCommandType.goLive);
      expect(AppVoiceParser.parse('افتح الملفات').type, VoiceCommandType.goHistory);
      expect(AppVoiceParser.parse('افتح الإعدادات').type, VoiceCommandType.goSettings);
      expect(AppVoiceParser.parse('settings').type, VoiceCommandType.goSettings);
    });

    test('hands-free document actions', () {
      expect(AppVoiceParser.parse('ارفع ملف').type, VoiceCommandType.pickDocument);
      expect(AppVoiceParser.parse('اختر PDF').type, VoiceCommandType.pickDocument);
      expect(AppVoiceParser.parse('ارفع صورة').type, VoiceCommandType.pickImage);
      expect(AppVoiceParser.parse('اقرأ المستند').type, VoiceCommandType.read);
      expect(AppVoiceParser.parse('الصفحة التالية').type, VoiceCommandType.nextPage);
      expect(AppVoiceParser.parse('الصفحة السابقة').type, VoiceCommandType.previousPage);
      expect(AppVoiceParser.parse('توقف').type, VoiceCommandType.stop);
      expect(AppVoiceParser.parse('اسكت').type, VoiceCommandType.stop);
      expect(AppVoiceParser.parse('كمل').type, VoiceCommandType.resume);
    });

    test('anything else is a question about what is on screen', () {
      // Summarize phrases are commands (see the fast-path group); these are not.
      expect(AppVoiceParser.parse('المستند ده عن إيه؟').type, VoiceCommandType.question);
      expect(AppVoiceParser.parse('إيه اللي قدامي؟').type, VoiceCommandType.question);
      expect(AppVoiceParser.parse('قولي هو ده إيه').type, VoiceCommandType.question);
    });
  });

  group('global voice controller', () {
    late _RecordingTts tts;
    late VoiceUiService voice;
    late _FakeSpeech stt;
    late GlobalVoiceController controller;
    late List<int> navigated;
    late List<VoiceCommand> documentCommands;

    setUp(() {
      tts = _RecordingTts();
      voice = VoiceUiService(tts: tts);
      stt = _FakeSpeech();
      navigated = [];
      documentCommands = [];
      controller = GlobalVoiceController(stt: stt, voice: voice)
        ..onNavigateTab = navigated.add
        ..onDocumentCommand = (command) async => documentCommands.add(command);
    });

    tearDown(() async {
      await controller.dispose();
    });

    test('"روح الرئيسية" from another tab switches to Home and announces it', () async {
      await controller.setScreen(3); // user is on the profile tab
      await controller.handleTranscript('روح الرئيسية');

      expect(navigated, [0]);
      expect(controller.tabIndex, 0);
      expect(tts.spoken.last, contains('الرئيسية'));
      expect(tts.spoken.last, contains('الخيارات المتاحة'));
    });

    test('hands-free page turns reach the document layer', () async {
      await controller.handleTranscript('الصفحة التالية');
      await controller.handleTranscript('ارفع ملف');

      expect(documentCommands.map((c) => c.type),
          [VoiceCommandType.nextPage, VoiceCommandType.pickDocument]);
    });

    test('"توقف" silences the app anywhere', () async {
      final before = tts.stops;
      await controller.handleTranscript('وقف');
      expect(tts.stops, greaterThan(before));
      expect(navigated, isEmpty);
    });

    test('a free-form question keeps the user\'s own words', () async {
      await controller.handleTranscript('المستند ده عن إيه؟');
      expect(documentCommands.single.type, VoiceCommandType.question);
      expect(documentCommands.single.transcript, 'المستند ده عن إيه؟');
    });

    test('"لخص المستند" is a summarize command, executed locally', () async {
      await controller.handleTranscript('لخص المستند');
      expect(documentCommands.single.type, VoiceCommandType.summarize);
    });
  });

  group('microphone arbitration with Go Live', () {
    late _FakeSpeech stt;
    late GlobalVoiceController controller;

    setUp(() {
      stt = _FakeSpeech();
      controller = GlobalVoiceController(stt: stt, voice: VoiceUiService(tts: _RecordingTts()));
    });

    tearDown(() async => controller.dispose());

    // The microphone contract changed on purpose. It used to be handed to Live
    // Assist on entering the tab, but the session only opened its own recogniser
    // when a session went live — so between opening the tab and pressing play
    // nothing listened at all, and "اقف" during a TTS timeout could not be heard.
    // One recogniser now serves the whole app, Go Live included.
    test('entering Go Live keeps the same microphone open', () async {
      await controller.start();
      expect(stt.listens, 1);
      expect(controller.listening, isTrue);

      await controller.setScreen(GlobalVoiceController.liveTabIndex);

      expect(controller.pausedForLive, isTrue, reason: 'the tab is recorded');
      expect(stt.stops, 0, reason: 'the recogniser must stay open in Go Live');
      expect(controller.listening, isTrue);
    });

    test('leaving Go Live never opens a second recogniser', () async {
      await controller.start();
      await controller.setScreen(GlobalVoiceController.liveTabIndex);
      await controller.setScreen(0);
      await controller.setScreen(GlobalVoiceController.liveTabIndex);

      expect(stt.stops, 0);
      expect(stt.listens, 1, reason: 'one microphone, from boot to shutdown');
    });
  });

  group('document upload announces its options', () {
    late Directory tempDir;
    late PrefsService prefs;
    late HiveService hive;
    late DocumentRepository repo;
    late _RecordingTts tts;
    late VoiceUiService voice;

    setUp(() async {
      final root = _scratch();
      if (!root.existsSync()) root.createSync(recursive: true);
      tempDir = Directory('${root.path}/voice_doc_${DateTime.now().microsecondsSinceEpoch}')
        ..createSync(recursive: true);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      prefs = await PrefsService.create();
      hive = HiveService();
      await hive.init(path: tempDir.path);
      final backend = MockBackend(hive, prefs);
      repo = DocumentRepository(
        BackendResolver(backend),
      );
      tts = _RecordingTts();
      voice = VoiceUiService(tts: tts);
    });

    tearDown(() async {
      await Hive.close();
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold the handle briefly.
      }
    });

    test('a loaded document is announced with the actions available on it', () async {
      final cubit = ScanCubit(repo, _FakeExtraction(), TtsService(), voice);
      addTearDown(cubit.close);
      final file = File('${tempDir.path}/report.pdf')..writeAsBytesSync(List<int>.filled(2048, 7));

      await cubit.upload(file.path, ScannedFileType.pdf);
      // The extraction runs off the upload future so the UI can settle first.
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(cubit.state.extractedText, isNotEmpty);
      final announcement = tts.spoken.join(' | ');
      expect(announcement, contains('الملف اتحمل خلاص'), reason: announcement);
      expect(announcement, contains('الخيارات المتاحة'));
      expect(announcement, contains('اقرأ المستند'));
      expect(announcement, contains('الصفحة التالية'));
      expect(announcement, contains('اسأل أي سؤال'));
    });

    test('a question with no document is answered instead of hanging', () async {
      final cubit = ScanCubit(repo, _FakeExtraction(), TtsService(), voice);
      addTearDown(cubit.close);

      await cubit.answerAboutDocument('المستند عن إيه؟');

      expect(tts.spoken.single, contains('مفيش ملف مفتوح'));
    });
  });

  group('documents fast path: "اقرأ" and "لخّص" act immediately', () {
    late Directory tempDir;
    late PrefsService prefs;
    late HiveService hive;
    late DocumentRepository repo;
    late _RecordingTts tts;
    late VoiceUiService voice;

    setUp(() async {
      final root = _scratch();
      if (!root.existsSync()) root.createSync(recursive: true);
      tempDir = Directory('${root.path}/voice_fast_${DateTime.now().microsecondsSinceEpoch}')
        ..createSync(recursive: true);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      prefs = await PrefsService.create();
      hive = HiveService();
      await hive.init(path: tempDir.path);
      final backend = MockBackend(hive, prefs);
      repo = DocumentRepository(
        BackendResolver(backend),
      );
      tts = _RecordingTts();
      voice = VoiceUiService(tts: tts);
    });

    tearDown(() async {
      await Hive.close();
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold the handle briefly.
      }
    });

    Future<ScanCubit> loaded() async {
      // The recording engine goes in as the cubit's TTS too, so the read path's
      // output is observable.
      final cubit = ScanCubit(repo, _FakeExtraction(), tts, voice);
      addTearDown(cubit.close);
      final file = File('${tempDir.path}/report.pdf')..writeAsBytesSync(List<int>.filled(2048, 7));
      await cubit.upload(file.path, ScannedFileType.pdf);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      tts.spoken.clear();
      return cubit;
    }

    test('say "اقرأ" → the page is read aloud in Arabic', () async {
      final cubit = await loaded();

      await cubit.readCurrentPageAloud();

      // `reading` is true only while the utterance is in flight, so by the time the
      // future completes it is back to false — the evidence is what was spoken.
      expect(cubit.state.reading, isFalse);
      expect(tts.spoken.join(' | '), contains('صفحة'),
          reason: 'the current page must be spoken: ${tts.spoken}');
      expect(tts.locales, isNotEmpty);
      // The whole app speaks one dialect: whatever the device offered, it is Arabic.
      expect(tts.locales.whereType<String>().every((l) => l.startsWith('ar')), isTrue,
          reason: 'spoken in ${tts.locales}');
    });

    test('say "اقرأ" before anything is extracted → announce, extract, then read',
        () async {
      final cubit = ScanCubit(repo, _FakeExtraction(), TtsService(), voice);
      addTearDown(cubit.close);

      await cubit.readCurrentPageAloud();

      expect(tts.spoken.first, contains('مفيش ملف مفتوح'),
          reason: 'nothing loaded: say so rather than stay silent');
    });

    test('say "لخّص" → announce, summarize, keep it on screen, read it in full',
        () async {
      final cubit = await loaded();

      await cubit.summarizeDocument();

      final spoken = tts.spoken.join(' | ');
      expect(spoken, contains('ثانية واحدة بلخصلك الملف'), reason: spoken);
      expect(spoken, contains(_FakeExtraction.cannedSummary),
          reason: 'the entire summary must be read aloud: $spoken');
      expect(cubit.state.summary, _FakeExtraction.cannedSummary,
          reason: 'and it must be on screen too');
      expect(cubit.state.summaryActive, isTrue);
    });

    test('after a summary, "اقرأ" reads the summary — not the pages', () async {
      final cubit = await loaded();
      await cubit.summarizeDocument();
      tts.spoken.clear();

      await cubit.readCurrentPageAloud();

      expect(tts.spoken.single, contains(_FakeExtraction.cannedSummary));
      expect(tts.spoken.single, isNot(contains('ارتفعت الإيرادات')));
    });

    test('turning a page leaves the summary behind', () async {
      final cubit = await loaded();
      await cubit.summarizeDocument();

      await cubit.nextPage();

      expect(cubit.state.summaryActive, isFalse);
    });
  });

  group('spoken touch feedback (widgets)', () {
    late _RecordingTts tts;
    late VoiceUiService voice;

    setUp(() {
      tts = _RecordingTts();
      voice = VoiceUiService(tts: tts);
      getIt.registerSingleton<VoiceUiService>(voice);
    });

    tearDown(() => getIt.reset());

    testWidgets('tapping a control speaks its name and runs the action', (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AccessibleControl(
            label: 'قراءة المستند',
            child: const SizedBox(height: 40, width: 120, child: Text('اقرأ')),
            onTap: () => taps++,
          ),
        ),
      ));

      await tester.tap(find.text('اقرأ'));
      // `testWidgets` runs on a fake clock: awaiting a real `Future.delayed`
      // here hangs forever, and pumping advances the fake one instead.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(taps, 1);
      expect(tts.spoken.single, contains('قراءة المستند'));
      expect(tts.spoken.single, contains('زر'));
    });

    testWidgets('toggling a switch speaks its new state', (tester) async {
      var value = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AccessibleSwitchTile(
              title: 'النطق التلقائي للأزرار والشاشات',
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ));

      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(value, isTrue);
      expect(tts.spoken.single, contains('النطق التلقائي للأزرار والشاشات'));
      expect(tts.spoken.single, contains('مفعّل'));
    });
  });
}
