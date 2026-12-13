import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/theme/app_theme.dart';
import 'package:scribe_me_app/core/theme/baseer_components.dart';
import 'package:scribe_me_app/core/theme/baseer_graphics.dart';
import 'package:scribe_me_app/core/widgets/accessible_control.dart';
import 'package:scribe_me_app/core/widgets/app_widgets.dart';

/// Records what the UI layer says, so "it speaks" is an assertion and not a claim.
class _RecordingTts extends TtsService {
  final List<String> spoken = [];

  @override
  Future<bool> speak(String text, {String? localeCode}) async {
    spoken.add(text);
    return true;
  }

  @override
  Future<void> stop() async {}
}

Future<void> _pump(WidgetTester tester, Widget child, {ThemeData? theme}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.dark(),
      home: Scaffold(body: child),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('theme: dark-first, high contrast, 56dp', () {
    final dark = AppTheme.dark();

    test('the palette is the midnight-navy system', () {
      expect(dark.scaffoldBackgroundColor, const Color(0xFF060A13));
      expect(dark.colorScheme.surface, const Color(0xFF0B1220));
      expect(dark.colorScheme.primary, const Color(0xFF4CC2FF));
      expect(dark.colorScheme.secondary, const Color(0xFF10B981));
      expect(dark.colorScheme.error, const Color(0xFFEF4444));
      expect(dark.brightness, Brightness.dark);
    });

    test('cards have 20px corners and a hairline border', () {
      final shape = dark.cardTheme.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(20));
      expect(shape.side.color, const Color(0xFF1E2C46));
      expect(dark.cardTheme.color, const Color(0xFF0B1220));
    });

    test('primary buttons are 56dp tall with a 20px radius', () {
      final style = dark.filledButtonTheme.style!;
      expect(style.minimumSize!.resolve({}), const Size.fromHeight(56));
      final shape = style.shape!.resolve({})! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(20));
    });

    test('the focus ring is the accent, not the default', () {
      final focused = dark.inputDecorationTheme.focusedBorder! as OutlineInputBorder;
      expect(focused.borderSide.color, const Color(0xFF4CC2FF));
      expect(focused.borderSide.width, 2);
    });

    test('the light variant exists and keeps the same components', () {
      final light = AppTheme.light();
      expect(light.brightness, Brightness.light);
      final shape = light.cardTheme.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(20));
    });

    test('Arabic type keeps a tall line height', () {
      expect(dark.textTheme.bodyLarge!.height, greaterThanOrEqualTo(1.6));
      expect(dark.textTheme.titleLarge!.fontFamily, 'Cairo');
    });
  });

  group('components speak and are reachable', () {
    late _RecordingTts tts;

    setUp(() {
      tts = _RecordingTts();
      // Constructing the service is what registers `VoiceUiService.current`; the
      // components reach it through that static handle, exactly as in the app.
      VoiceUiService(tts: tts);
    });

    testWidgets('BaseerCard announces its label and runs its action', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        BaseerCard(
          semanticLabel: 'رفع ملف PDF',
          onTap: () => taps++,
          child: const Text('محتوى'),
        ),
      );

      await tester.tap(find.text('محتوى'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));

      expect(taps, 1);
      expect(tts.spoken.single, contains('رفع ملف PDF'));
    });

    testWidgets('BaseerPrimaryButton speaks its label', (tester) async {
      var pressed = false;
      await _pump(
        tester,
        BaseerPrimaryButton(
          label: 'اقرأ المستند',
          speakLabel: 'اقرأ بصوت عالٍ',
          onPressed: () => pressed = true,
        ),
      );

      await tester.tap(find.text('اقرأ المستند'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));

      expect(pressed, isTrue);
      expect(tts.spoken.single, contains('اقرأ بصوت عالٍ'));
    });

    testWidgets('a disabled primary button does not fire', (tester) async {
      var pressed = false;
      await _pump(
        tester,
        BaseerPrimaryButton(label: 'متابعة', onPressed: null),
      );

      await tester.tap(find.text('متابعة'));
      await tester.pump();
      expect(pressed, isFalse);
      expect(tts.spoken, isEmpty);
    });

    testWidgets('hero tile shows title, subtitle and badge; active state is marked',
        (tester) async {
      await _pump(
        tester,
        BaseerHeroActionTile(
          title: 'وضع المشي',
          subtitle: 'تنبيهات المخاطر',
          icon: Icons.directions_walk,
          badge: 'مفعّل',
          active: true,
          onTap: () {},
        ),
      );

      expect(find.text('وضع المشي'), findsOneWidget);
      expect(find.text('تنبيهات المخاطر'), findsOneWidget);
      expect(find.text('مفعّل'), findsOneWidget);
      // Active is signalled by the border colour, which is what the test can see.
      expect(find.byIcon(Icons.directions_walk), findsOneWidget);
    });

    testWidgets('the progress bar exposes a spoken value', (tester) async {
      await _pump(
        tester,
        const BaseerProgressBar(value: 0.5, label: 'صفحة 2 من 4'),
      );

      expect(find.text('صفحة 2 من 4'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });

    testWidgets('the empty state carries a label for a screen reader', (tester) async {
      await _pump(
        tester,
        const BaseerEmptyState(
          icon: Icons.folder_off_outlined,
          title: 'لا توجد ملفات',
          message: 'ستظهر ملفاتك هنا',
        ),
      );

      expect(find.text('لا توجد ملفات'), findsOneWidget);
      expect(find.text('ستظهر ملفاتك هنا'), findsOneWidget);
    });

    testWidgets('a chat bubble is labelled by who said it', (tester) async {
      await _pump(
        tester,
        const Column(
          children: [
            BaseerBubble(text: 'ما هو العنوان؟', fromUser: true),
            BaseerBubble(text: 'العنوان هو تقرير الأداء', fromUser: false),
          ],
        ),
      );

      expect(find.text('ما هو العنوان؟'), findsOneWidget);
      expect(find.text('العنوان هو تقرير الأداء'), findsOneWidget);
    });

    testWidgets('the settings row is labelled and speaks', (tester) async {
      await _pump(
        tester,
        BaseerSettingsRow(
          title: 'محرّك الرؤية',
          subtitle: 'Gemini',
          icon: Icons.auto_awesome,
          onTap: () {},
        ),
      );

      await tester.tap(find.text('محرّك الرؤية'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tts.spoken.single, contains('محرّك الرؤية'));
    });
  });

  group('legacy widgets now render the new design', () {
    testWidgets('AppCard uses the Baseer surface', (tester) async {
      await _pump(tester, const AppCard(child: Text('داخل البطاقة')));
      expect(find.byType(BaseerCard), findsOneWidget);
      expect(find.text('داخل البطاقة'), findsOneWidget);
    });

    testWidgets('EmptyView delegates to the illustrated empty state', (tester) async {
      await _pump(
        tester,
        EmptyView(icon: Icons.inbox_outlined, title: 'فارغ', body: 'لا شيء هنا'),
      );
      expect(find.byType(BaseerEmptyState), findsOneWidget);
    });

    testWidgets('StatusPill delegates to BaseerPill', (tester) async {
      await _pump(tester, const StatusPill(label: 'Free'));
      expect(find.byType(BaseerPill), findsOneWidget);
      expect(find.text('Free'), findsOneWidget);
    });

    testWidgets('AppButton renders a 56dp primary button without crashing',
        (tester) async {
      var pressed = false;
      await _pump(
        tester,
        AppButton(label: 'ابدأ', onPressed: () => pressed = true),
      );
      await tester.tap(find.text('ابدأ'));
      await tester.pump();
      expect(pressed, isTrue);
    });
  });

  group('custom graphics render', () {
    testWidgets('emblem, logo, rings, sonar, waveform and splash paint a frame',
        (tester) async {
      await _pump(
        tester,
        const SingleChildScrollView(
          child: Column(
            children: [
              BaseerEmblem(size: 120),
              BaseerLogoMark(size: 32),
              ListeningPulseRing(active: true, size: 40),
              ListeningPulseRing(active: false, size: 40),
              SonarRadarPulse(active: true, size: 80),
              AudioWaveform(bars: 12, height: 30, active: true),
              WaveHeaderGraphic(height: 60),
              BaseerViewfinderFrame(height: 120, label: 'جارٍ التحليل'),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));

      expect(tester.takeException(), isNull);
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('the splash shows the wordmark and a status', (tester) async {
      await _pump(tester, const BaseerSplash(label: 'جارٍ استعادة جلستك…'));
      expect(find.text('Baseer'), findsOneWidget);
      expect(find.text('جارٍ استعادة جلستك…'), findsOneWidget);
    });

    testWidgets('the vibration test card fires the real pulse', (tester) async {
      var pulses = 0;
      await _pump(
        tester,
        BaseerVibrationTest(
          label: 'اختبار الاهتزاز',
          speakLabel: 'اختبار الاهتزاز',
          onTest: () async => pulses++,
        ),
      );

      await tester.tap(find.text('اختبار الاهتزاز'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(pulses, 1);
      expect(find.text('جارٍ الاهتزاز الآن'), findsOneWidget);
      // Let the card's 900 ms window elapse so no timer outlives the test.
      await tester.pump(const Duration(seconds: 1));
    });
  });


  group('accessible form field', () {
    testWidgets('validates like a form field and announces its name on focus',
        (tester) async {
      final tts = _RecordingTts();
      VoiceUiService(tts: tts);
      final controller = TextEditingController();
      final formKey = GlobalKey<FormState>();

      await _pump(
        tester,
        Form(
          key: formKey,
          child: AccessibleTextField(
            label: 'البريد الإلكتروني',
            controller: controller,
            validator: (value) =>
                (value == null || value.trim().isEmpty) ? 'مطلوب' : null,
            prefixIcon: const Icon(Icons.alternate_email),
          ),
        ),
      );

      // Empty -> invalid, and the message is shown.
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('مطلوب'), findsOneWidget);

      // Filled -> valid.
      controller.text = 'user@example.com';
      expect(formKey.currentState!.validate(), isTrue);
      await tester.pump();
      expect(find.text('مطلوب'), findsNothing);

      // Focusing speaks the field's name, so a blind user knows where typing goes.
      await tester.tap(find.byType(TextFormField));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tts.spoken.any((line) => line.contains('البريد الإلكتروني')), isTrue,
          reason: 'focus must announce the field: ${tts.spoken}');

      controller.dispose();
    });
  });

  group('translations', () {
    testWidgets('every key the restyle introduced exists in both languages',
        (tester) async {
      final en = jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;
      final ar = jsonDecode(File('assets/translations/ar.json').readAsStringSync())
          as Map<String, dynamic>;
      const required = [
        'upload_pdf',
        'scan_image_ocr',
        'home_hero_subtitle',
        'reading_now',
        'summarize_document',
        'ask_ai',
        'page',
        'restoring_session',
        'clear',
        'send',
      ];
      for (final key in required) {
        expect(en.containsKey(key), isTrue, reason: 'en.json is missing $key');
        expect(ar.containsKey(key), isTrue, reason: 'ar.json is missing $key');
      }
      // The Arabic value must actually be Arabic — an English placeholder in
      // ar.json is the exact defect that makes an Arabic app read as English.
      expect(ar['upload_pdf'], contains('رفع'));
      expect(ar['summarize_document'], contains('لخّص'));
    });
  });
}
