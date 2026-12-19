import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/device_control_service.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/voice/ai_voice_action_executor.dart';
import 'package:scribe_me_app/core/voice/device_voice_parser.dart';
import 'package:scribe_me_app/core/voice/voice_action.dart';

/// Records what was said, so a confirmation that never happened is visible.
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

/// Fixed-response HTTP adapter for the Groq path (mirrors the helper in
/// pdf_and_provider_test.dart).
class _FixedAdapter implements HttpClientAdapter {
  _FixedAdapter(this.status, this.body);

  final int status;
  final String body;
  final List<String> requestedUrls = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUrls.add(options.uri.toString());
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VoiceActionParser phone-control contract', () {
    test('parses each phone-control action', () {
      final cases = {
        '{"action":"open_app","app":"واتساب"}': VoiceActionType.openApp,
        '{"action":"click_element","target":"إرسال"}': VoiceActionType.clickElement,
        '{"action":"type_text","text":"أنا جاي دلوقتي"}': VoiceActionType.typeText,
        '{"action":"device_global","control":"back"}': VoiceActionType.deviceGlobal,
        '{"action":"device_setting","setting":"torch","enabled":true}':
            VoiceActionType.deviceSetting,
        '{"action":"read_notifications"}': VoiceActionType.readNotifications,
        '{"action":"read_screen"}': VoiceActionType.readScreen,
        '{"action":"set_vision_provider","provider":"groq"}':
            VoiceActionType.setVisionProvider,
      };
      cases.forEach((raw, expected) {
        expect(VoiceActionParser.parse(raw)?.type, expected, reason: raw);
      });
    });

    test('keeps the spoken payloads intact', () {
      final open = VoiceActionParser.parse('{"action":"open_app","app":"واتساب"}')!;
      expect(open.appName, 'واتساب');
      final type = VoiceActionParser.parse(
        '{"action":"type_text","text":"أنا جاي بعد عشر دقايق"}',
      )!;
      expect(type.textToType, 'أنا جاي بعد عشر دقايق');
      final setting = VoiceActionParser.parse(
        '{"action":"device_setting","setting":"wifi","enabled":false}',
      )!;
      expect(setting.settingName, 'wifi');
      expect(setting.enabled, isFalse);
    });

    test('rejects invented globals, settings and empty payloads', () {
      expect(
        VoiceActionParser.parse('{"action":"device_global","control":"explode"}'),
        isNull,
      );
      expect(
        VoiceActionParser.parse(
          '{"action":"device_setting","setting":"satellite"}',
        ),
        isNull,
      );
      expect(VoiceActionParser.parse('{"action":"open_app","app":""}'), isNull);
      expect(VoiceActionParser.parse('{"action":"click_element"}'), isNull);
      expect(VoiceActionParser.parse('{"action":"type_text","text":"  "}'), isNull);
    });
  });

  group('DeviceVoiceParser (offline Egyptian phone commands)', () {
    test('opens other apps by their Arabic name', () {
      final action = DeviceVoiceParser.parse('افتح واتساب');
      expect(action?.type, VoiceActionType.openApp);
      expect(action?.appName, contains('واتساب'));

      final viaTatbiq = DeviceVoiceParser.parse('افتح تطبيق فيسبوك');
      expect(viaTatbiq?.appName, contains('فيسبوك'));
    });

    test('never steals in-app destinations', () {
      // "افتح الكاميرا" is Baseer's own scanner, handled by navigation first.
      expect(DeviceVoiceParser.parse('افتح الكاميرا'), isNull);
      expect(DeviceVoiceParser.parse('افتح الإعدادات'), isNull);
    });

    test('toggles the torch and volume in Egyptian', () {
      final torchOn = DeviceVoiceParser.parse('شغل الكشاف');
      expect(torchOn?.settingName, 'torch');
      expect(torchOn?.enabled, isTrue);

      final torchOff = DeviceVoiceParser.parse('طفي الكشاف');
      expect(torchOff?.settingName, 'torch');
      expect(torchOff?.enabled, isFalse);

      expect(DeviceVoiceParser.parse('علي الصوت')?.settingName, 'volumeUp');
      expect(DeviceVoiceParser.parse('وطي الصوت')?.settingName, 'volumeDown');
    });

    test('clicks by spoken label, dropping a leading "زر"', () {
      final click = DeviceVoiceParser.parse('دوس على إرسال');
      expect(click?.type, VoiceActionType.clickElement);
      expect(click?.target, contains('ارسال'));

      final withButton = DeviceVoiceParser.parse('دوس على زر الارسال');
      expect(withButton?.target, isNot(contains('زر')));
    });

    test('types exactly what the user dictated', () {
      final action = DeviceVoiceParser.parse('اكتب انا جاي بعد عشر دقايق');
      expect(action?.type, VoiceActionType.typeText);
      expect(action?.textToType, 'انا جاي بعد عشر دقايق');
    });

    test('reads notifications and the current screen', () {
      expect(
        DeviceVoiceParser.parse('اقرأ إشعاراتي')?.type,
        VoiceActionType.readNotifications,
      );
      expect(
        DeviceVoiceParser.parse('إيه اللي على الشاشة دلوقتي')?.type,
        VoiceActionType.readScreen,
      );
    });

    test('the notifications panel is not read as "read them"', () {
      final panel = DeviceVoiceParser.parse('افتح الإشعارات');
      expect(panel?.type, VoiceActionType.deviceGlobal);
      expect(panel?.control, 'notifications');
    });

    test('back and lock-screen globals', () {
      expect(DeviceVoiceParser.parse('ارجع')?.control, 'back');
      expect(DeviceVoiceParser.parse('اقفل التليفون')?.control, 'lockScreen');
    });

    test('leaves camera/document phrases to their own paths', () {
      expect(DeviceVoiceParser.parse('اقرأ النص'), isNull);
      expect(DeviceVoiceParser.parse('لخصلي الملف'), isNull);
      expect(DeviceVoiceParser.parse('اشرح اللي قدامي'), isNull);
      expect(DeviceVoiceParser.parse('إيه الجو النهاردة؟'), isNull);
    });
  });

  group('executor phone control confirmations', () {
    late _RecordingTts tts;
    late AiVoiceActionExecutor executor;

    setUp(() {
      tts = _RecordingTts();
      executor = AiVoiceActionExecutor(voice: VoiceUiService(tts: tts));
    });

    test('openApp confirms in Egyptian when the package launched', () async {
      executor.onOpenApp = (app) async => app;
      final ran = await executor.execute(
        const VoiceAction(type: VoiceActionType.openApp, appName: 'واتساب'),
      );
      expect(ran, isTrue);
      expect(tts.spoken.join(' '), contains('فتحتلك واتساب'));
    });

    test('openApp names the fix when nothing launched', () async {
      executor.onOpenApp = (app) async => null;
      await executor.execute(
        const VoiceAction(type: VoiceActionType.openApp, appName: 'تيليجرام'),
      );
      expect(tts.spoken.join(' '), contains('معرفتش افتح تيليجرام'));
      expect(tts.spoken.join(' '), contains('خدمة التحكم'));
    });

    test('click and type confirm what was done', () async {
      String? typed;
      executor.onClickElement = (target) async => true;
      executor.onTypeText = (text) async {
        typed = text;
        return true;
      };
      await executor.execute(
        const VoiceAction(type: VoiceActionType.clickElement, target: 'إرسال'),
      );
      await executor.execute(
        const VoiceAction(
          type: VoiceActionType.typeText,
          textToType: 'أنا جاي دلوقتي',
        ),
      );
      expect(typed, 'أنا جاي دلوقتي');
      expect(tts.spoken.join(' '), contains('دست على إرسال'));
      expect(tts.spoken.join(' '), contains('كتبت: أنا جاي دلوقتي'));
    });

    test('torch done vs wifi opened-settings are worded differently', () async {
      executor.onDeviceSetting = (setting, enabled) async =>
          setting == 'torch' ? 'done' : 'opened_settings';
      await executor.execute(
        const VoiceAction(
          type: VoiceActionType.deviceSetting,
          settingName: 'torch',
          enabled: true,
        ),
      );
      await executor.execute(
        const VoiceAction(
          type: VoiceActionType.deviceSetting,
          settingName: 'wifi',
          enabled: true,
        ),
      );
      final said = tts.spoken.join(' ');
      expect(said, contains('شغّلت الكشاف'));
      expect(said, contains('فتحتلك إعدادات الواي فاي'));
    });

    test('reads notifications aloud, and says so when there are none', () async {
      executor.onReadNotifications = () async => ['أحمد: وصلت البيت', 'تنبيه: اجتماع بكرة'];
      await executor.execute(const VoiceAction(type: VoiceActionType.readNotifications));
      expect(tts.spoken.join(' '), contains('أحمد: وصلت البيت'));

      tts.spoken.clear();
      executor.onReadNotifications = () async => const [];
      await executor.execute(const VoiceAction(type: VoiceActionType.readNotifications));
      expect(tts.spoken.join(' '), contains('مفيش إشعارات'));
    });

    test('reads the current screen from accessibility labels', () async {
      executor.onReadScreen = () async => ['واتساب', 'إرسال (زر)'];
      await executor.execute(const VoiceAction(type: VoiceActionType.readScreen));
      expect(tts.spoken.join(' '), contains('اللي على الشاشة'));
      expect(tts.spoken.join(' '), contains('إرسال (زر)'));
    });
  });

  group('DeviceControlService channel contract', () {
    const channel = MethodChannel('com.scribe_me.device_control');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() async {
      await messenger.setMockMethodCallHandler(channel, null);
    });

    test('parses screen nodes from the native side', () async {
      await messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getScreenNodes') {
          return [
            {
              'text': 'إرسال',
              'description': '',
              'className': 'android.widget.Button',
              'clickable': true,
              'enabled': true,
              'viewId': 'com.whatsapp:id/send',
              'packageName': 'com.whatsapp',
              'centerX': 100,
              'centerY': 200,
            },
            {
              'text': '',
              'description': 'بحث',
              'className': 'android.widget.ImageView',
              'clickable': true,
              'enabled': true,
              'packageName': 'com.whatsapp',
              'centerX': 10,
              'centerY': 20,
            },
          ];
        }
        return null;
      });

      final nodes = await DeviceControlService().getScreenNodes();
      expect(nodes, hasLength(2));
      expect(nodes.first.label, 'إرسال');
      expect(nodes.first.isButtonLike, isTrue);
      // Icon buttons are reachable by description when they have no text.
      expect(nodes.last.label, 'بحث');
    });

    test('launchApp returns the package, null when nothing matched', () async {
      await messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launchApp') {
          final name = call.arguments['name'] as String;
          return name == 'واتساب'
              ? {'ok': true, 'packageName': 'com.whatsapp'}
              : {'ok': false};
        }
        return null;
      });

      final service = DeviceControlService();
      expect(await service.launchApp('واتساب'), 'com.whatsapp');
      expect(await service.launchApp('مش موجود'), isNull);
    });

    test('parses recent notifications newest-first', () async {
      await messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getRecentNotifications') {
          return [
            {'title': 'أحمد', 'text': 'وصلت البيت', 'packageName': 'com.whatsapp', 'postTime': 2},
            {'title': '', 'text': 'اجتماع بكرة ١٠ الصبح', 'packageName': 'com.google.android.calendar', 'postTime': 1},
          ];
        }
        return null;
      });

      final items = await DeviceControlService().getRecentNotifications();
      expect(items, hasLength(2));
      expect(items.first.spokenLine, 'أحمد: وصلت البيت');
      expect(items.last.spokenLine, 'اجتماع بكرة ١٠ الصبح');
    });
  });

  group('Groq vision provider', () {
    VisionService groqVision(_FixedAdapter adapter) {
      final dio = Dio()..httpClientAdapter = adapter;
      return VisionService(
        dio: dio,
        apiKey: '',
        geminiKey: '',
        groqKey: 'test-groq-key',
      )..setPreference(VisionProviderPreference.groq);
    }

    test('groq-only preference calls the Groq endpoint and returns text', () async {
      final body = jsonEncode({
        'choices': [
          {
            'message': {'content': 'قدامك كرسي على يمينك، خلي بالك'},
          },
        ],
      });
      final adapter = _FixedAdapter(200, body);
      final description = await groqVision(adapter).describe(
        Uint8List.fromList([1, 2, 3]),
        arabic: true,
      );
      expect(description.source, VisionSource.remote);
      expect(description.text, contains('كرسي'));
      expect(adapter.requestedUrls.single, contains('api.groq.com'));
    });

    test('groq-only failure is reported, not silently downgraded', () async {
      final adapter = _FixedAdapter(500, '{"error":"boom"}');
      final description = await groqVision(adapter).describe(
        Uint8List.fromList([1, 2, 3]),
        arabic: true,
      );
      expect(description.source, VisionSource.unavailable);
      expect(description.note, 'groq_unavailable');
    });
  });
}
