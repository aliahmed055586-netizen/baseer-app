import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/azure_tts_player.dart';
import 'package:scribe_me_app/core/services/baseer_prompts.dart';
import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/voice/global_voice_controller.dart';
import 'package:scribe_me_app/core/voice/voice_command.dart';

class _Player extends AzureTtsPlayer {
  _Player() : super(baseUrl: 'https://speech.invalid', enabled: true);
  final clips = <BaseerPrompt>[];
  int requests = 0;
  @override
  Future<bool> playPrompt(BaseerPrompt prompt, bool Function() current) async {
    clips.add(prompt);
    return current();
  }
  @override
  Future<int> play(List<String> chunks, bool Function() current) async {
    requests++;
    return 0;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('every bundled prompt has audio', () {
    for (final prompt in BaseerPrompt.values) {
      expect(File(prompt.path).lengthSync(), greaterThan(1000));
    }
  });
  test('offline screen clip, no cloud request or double reading', () async {
    final player = _Player()..enabled = false;
    final voice = VoiceUiService(tts: TtsService(neural: player));
    await voice.announceScreen('الرئيسية');
    voice.screenReader = true;
    await voice.announceScreen('حسابي');
    expect(player.clips, [BaseerPrompt.home]);
    expect(player.requests, 0);
  });
  test('outage warns once and next request retries without device fallback', () async {
    final player = _Player();
    final tts = TtsService(neural: player);
    expect(player.allowDeviceFallback, isFalse);
    expect(await tts.speak('اقرأ النص', localeCode: 'ar'), isFalse);
    expect(await tts.speak('نص جديد', localeCode: 'ar'), isFalse);
    expect(player.requests, 2);
    expect(player.clips, [BaseerPrompt.unavailable]);
  });
  test('Egyptian commands reach local handlers and ignore partial camera requests', () async {
    final player = _Player();
    final log = <String>[];
    final controller = GlobalVoiceController(stt: SpeechService(), voice: VoiceUiService(tts: TtsService(neural: player)))
      ..onBack = () async { log.add('back'); }
      ..onVoiceSettings = () async { log.add('sound'); }
      ..onCamera = (v) async => log.add('camera $v');
    await controller.handleTranscript('شغل الكاميرا', isFinal: false);
    for (final cmd in ['شغّل الكاميرا', 'اقفل الكاميرا', 'ارجع', 'افتح إعدادات الصوت', 'مساعدة']) {
      await controller.handleTranscript('يا بصير، $cmd');
    }
    expect(log, ['camera true','camera false','back','sound']);
    expect(player.clips, [BaseerPrompt.help]);
    expect(AppVoiceParser.parse('افتح كتاب').type, VoiceCommandType.pickDocument);
  });
  test('silence is recoverable but permission denial is not', () {
    expect(SpeechService.recoverable('error_no_match'), isTrue);
    expect(SpeechService.recoverable('error_permission'), isFalse);
  });
}
