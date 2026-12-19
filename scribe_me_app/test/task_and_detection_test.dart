import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/voice/global_voice_controller.dart';
import 'package:scribe_me_app/core/voice/voice_action.dart';
import 'package:scribe_me_app/core/voice/voice_task.dart';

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

VoiceTaskRunner _runner(
  _RecordingTts tts, {
  required List<String> log,
  bool openOk = true,
  bool clickOk = true,
  bool typeOk = true,
  Future<bool> Function(String question)? confirm,
}) {
  return VoiceTaskRunner(
    voice: VoiceUiService(tts: tts),
    onOpenApp: (app) async {
      log.add('open:$app');
      return openOk;
    },
    onClickElement: (target) async {
      log.add('click:$target');
      return clickOk;
    },
    onTypeText: (text) async {
      log.add('type:$text');
      return typeOk;
    },
    onDeviceGlobal: (action) async {
      log.add('global:$action');
      return true;
    },
    confirm: confirm,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TaskVoiceParser', () {
    test('WhatsApp message sentence becomes open -> tap chat -> type', () {
      final task = TaskVoiceParser.parse(
        'افتح واتساب وابعت لأحمد رسالة أنا جاي بعد عشر دقايق',
      );
      expect(task, isNotNull);
      expect(task!.steps.map((s) => s.type), [
        VoiceActionType.openApp,
        VoiceActionType.clickElement,
        VoiceActionType.typeText,
      ]);
      expect(task.steps[0].appName, contains('واتساب'));
      expect(task.steps[1].target, contains('احمد'));
      expect(task.steps[2].textToType, contains('انا جاي'));
    });

    test('send without opening still opens WhatsApp first', () {
      final task = TaskVoiceParser.parse('ابعت لأحمد رسالة سلام عليكم');
      expect(task, isNotNull);
      expect(task!.steps.first.type, VoiceActionType.openApp);
      expect(task.steps.first.appName, contains('واتساب'));
    });

    test('conjunction chains parse step by step', () {
      final task = TaskVoiceParser.parse(
        'افتح واتساب وبعدين دوس على بحث وبعدين اكتب أهلا بيك',
      );
      expect(task, isNotNull);
      expect(task!.steps.map((s) => s.type), [
        VoiceActionType.openApp,
        VoiceActionType.clickElement,
        VoiceActionType.typeText,
      ]);
    });

    test('a single action is not a task', () {
      expect(TaskVoiceParser.parse('افتح واتساب'), isNull);
      expect(TaskVoiceParser.parse('اقرأ النص'), isNull);
      expect(TaskVoiceParser.parse('إيه الجو النهاردة'), isNull);
    });

    test('send targets are recognised for the confirmation gate', () {
      expect(TaskVoiceParser.isSendOrCallTarget('إرسال'), isTrue);
      expect(TaskVoiceParser.isSendOrCallTarget('زر الاتصال'), isTrue);
      expect(TaskVoiceParser.isSendOrCallTarget('بحث'), isFalse);
    });
  });

  group('VoiceActionParser do_task', () {
    test('parses ordered steps and drops nested tasks', () {
      const raw =
          '{"action":"do_task","steps":['
          '{"action":"open_app","app":"واتساب"},'
          '{"action":"click_element","target":"احمد"},'
          '{"action":"type_text","text":"أنا جاي"},'
          '{"action":"do_task","steps":[{"action":"open_app","app":"فيسبوك"}]},'
          '{"action":"explode"}'
          ']}';
      final action = VoiceActionParser.parse(raw);
      expect(action?.type, VoiceActionType.doTask);
      expect(action!.subActions.map((s) => s.type), [
        VoiceActionType.openApp,
        VoiceActionType.clickElement,
        VoiceActionType.typeText,
      ]);
    });

    test('empty steps are rejected', () {
      expect(VoiceActionParser.parse('{"action":"do_task","steps":[]}'), isNull);
      expect(VoiceActionParser.parse('{"action":"do_task"}'), isNull);
    });
  });

  group('VoiceTaskRunner', () {
    test('runs steps in order and announces completion', () async {
      final log = <String>[];
      final tts = _RecordingTts();
      final runner = _runner(tts, log: log);
      final task = TaskVoiceParser.parse(
        'افتح واتساب وابعت لأحمد رسالة أنا جاي',
      )!;
      final result = await runner.run(task);
      expect(result.completed, isTrue);
      expect(log.first, contains('open:'));
      expect(log, hasLength(3));
      expect(tts.spoken.join(' '), contains('خلصت المهمة'));
    });

    test('stops before sending when confirmation is declined', () async {
      final log = <String>[];
      final tts = _RecordingTts();
      String? asked;
      final runner = _runner(
        tts,
        log: log,
        confirm: (question) async {
          asked = question;
          return false;
        },
      );
      const task = VoiceTask(steps: [
        VoiceAction(type: VoiceActionType.openApp, appName: 'واتساب'),
        VoiceAction(type: VoiceActionType.clickElement, target: 'أحمد'),
        VoiceAction(type: VoiceActionType.typeText, textToType: 'أنا جاي'),
        VoiceAction(type: VoiceActionType.clickElement, target: 'إرسال'),
      ]);
      final result = await runner.run(task);
      expect(result.completed, isFalse);
      expect(result.stoppedBeforeSend, isTrue);
      expect(asked, contains('ابعت'));
      // The send tap must never reach the device.
      expect(log.where((e) => e.contains('إرسال')), isEmpty);
      expect(log, hasLength(3));
    });

    test('sends only after an affirmative confirmation', () async {
      final log = <String>[];
      final runner = _runner(
        _RecordingTts(),
        log: log,
        confirm: (question) async => true,
      );
      const task = VoiceTask(steps: [
        VoiceAction(type: VoiceActionType.clickElement, target: 'إرسال'),
      ]);
      final result = await runner.run(task);
      expect(result.completed, isTrue);
      expect(log, ['click:إرسال']);
    });

    test('a failed step stops the rest of the task', () async {
      final log = <String>[];
      final runner = _runner(_RecordingTts(), log: log, openOk: false);
      const task = VoiceTask(steps: [
        VoiceAction(type: VoiceActionType.openApp, appName: 'واتساب'),
        VoiceAction(type: VoiceActionType.typeText, textToType: 'أهلا'),
      ]);
      final result = await runner.run(task);
      expect(result.completed, isFalse);
      expect(result.failedStepIndex, 0);
      expect(result.stoppedBeforeSend, isFalse);
      expect(log, hasLength(1));
    });

    test('no confirmation handler means no sending, ever', () async {
      final log = <String>[];
      final runner = _runner(_RecordingTts(), log: log);
      const task = VoiceTask(steps: [
        VoiceAction(type: VoiceActionType.clickElement, target: 'إرسال'),
      ]);
      final result = await runner.run(task);
      expect(result.stoppedBeforeSend, isTrue);
      expect(log, isEmpty);
    });
  });

  group('confirmation answers', () {
    test('Egyptian affirmations count, refusals do not', () {
      for (final phrase in ['ايوه ابعت', 'تمام', 'موافق', 'yes', 'اكيد ابعت']) {
        expect(GlobalVoiceController.affirmativeAnswer(phrase), isTrue, reason: phrase);
      }
      for (final phrase in ['لا', 'لا استنى', 'الغي', 'مش دلوقتي']) {
        expect(GlobalVoiceController.affirmativeAnswer(phrase), isFalse, reason: phrase);
      }
    });
  });

  group('DetectedObject direction and distance', () {
    DetectedObject obj(
      String label, {
      double left = 0.1,
      double right = 0.3,
      double top = 0.2,
      double bottom = 0.8,
      double confidence = 0.9,
    }) =>
        DetectedObject(
          label: label,
          confidence: confidence,
          left: left,
          top: top,
          right: right,
          bottom: bottom,
        );

    test('a tall box on the left is close and on the left', () {
      final car = obj('Car');
      expect(car.centerX, closeTo(0.2, 0.001));
      expect(car.directionAr, 'على شمالك');
      expect(car.proximity, ProximityLevel.close);
      expect(car.labelAr, 'عربية');
    });

    test('a small centered box is far and ahead', () {
      final person = obj('Person', left: 0.45, right: 0.55, top: 0.8, bottom: 0.95);
      expect(person.directionAr, 'قدامك');
      expect(person.proximity, ProximityLevel.none);
      expect(person.labelAr, 'شخص');
    });

    test('a medium box is a few steps away', () {
      final chair = obj('Chair', left: 0.7, right: 0.9, top: 0.5, bottom: 0.8);
      expect(chair.directionAr, 'على يمينك');
      expect(chair.proximity, ProximityLevel.near);
    });

    test('the composed sentence speaks Egyptian labels with place and distance', () {
      final sentence = VisionService.composeObjectSentence(
        [
          obj('Car'),
          obj('Person', left: 0.45, right: 0.55, top: 0.8, bottom: 0.95),
          obj('Car', left: 0.7, right: 0.9), // duplicate label: dropped
        ],
        arabic: true,
      );
      expect(sentence, isNotNull);
      expect(sentence, contains('عربية على شمالك قريب أوي'));
      expect(sentence, contains('شخص قدامك بعيد شوية'));
      expect('عربية'.allMatches(sentence!).length, 1);
    });

    test('empty detections compose to null (caller falls back to labels)', () {
      expect(
        VisionService.composeObjectSentence(const [], arabic: true),
        isNull,
      );
    });
  });
}
