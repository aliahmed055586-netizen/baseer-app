import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/platform_bridge.dart';
import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/voice/global_voice_controller.dart';
import 'package:scribe_me_app/core/voice/phone_assistant.dart';
import 'recording_tts.dart';

class _Bridge extends PlatformBridge {
  @override
  Future<bool> startAudioRecordingService() async => true;
  @override
  Future<bool> stopAudioRecordingService() async => true;
  @override
  Future<bool> isScreenShareRunning() async => false;
}
class _Recognizer extends SpeechService {
  @override
  Future<bool> init({String preferred = 'ar_EG'}) async => true;
  @override
  bool get isListening => true;
  @override
  Future<void> listen({Duration? forDuration, Duration? pauseFor}) async {}
  @override
  Future<void> cancel() async {}
}
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('explicit wake word and verb preserve the message itself', () {
    expect(MessageCommand.addressed('يا نور، ابعت واتساب لأحمد وقوله هتأخر!', 'نور'), 'ابعت واتساب لأحمد وقوله هتأخر!');
    expect(MessageCommand.addressed('نور أكد الإرسال','نور'), isNull);
    expect(MessageCommand.parse('ابعت واتساب لأحمد وقوله هتأخر!'), (name: 'أحمد', body: 'هتأخر!'));
    expect(MessageCommand.parse('ما تبعتش واتساب لأحمد'), isNull);
    expect(MessageCommand.choice('التاني'), 1);
  });
  for (final action in ['أكّد الإرسال','إلغاء','تمام','مهلة']) {
    testWidgets('only a fresh explicit confirmation sends once: $action', (tester) async {
      final stt = _Recognizer();
      final tts = RecordingTts();
      final voice = GlobalVoiceController(stt: stt, voice: VoiceUiService(tts: tts));
      final session = PhoneAssistant(voice, stt, tts, _Bridge(), () => true);
      final sent = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(PhoneAssistant.channel, (call) async {
        if (call.method == 'find') return [{'name':'أحمد','phone':'201000000012'}];
        if (call.method == 'confirm') sent.add(call);
        return true;
      });
      await session.start('نور', whatsapp: true);
      session.background = true;
      void say(String text) => voice.handleRecognisedForTest('يا نور، $text');
      say('ابعت واتساب لأحمد وقوله هتأخر');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tts.arabic.single, contains('هتأخر'));
      expect(sent, isEmpty);
      if (action == 'مهلة') await tester.pump(const Duration(seconds: 31));
      say(action == 'مهلة' ? 'أكد الإرسال' : action);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      say('أكد الإرسال');
      await tester.pump();
      expect(sent.length, action == 'أكّد الإرسال' ? 1 : 0);
      session.dispose();
    });
  }
}
