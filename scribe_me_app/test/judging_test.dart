import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scribe_me_app/core/storage/prefs_service.dart';
import 'package:scribe_me_app/core/services/scene_clips.dart';
import 'package:scribe_me_app/core/services/azure_tts_player.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';

class _Samples extends AzureTtsPlayer {
  _Samples() : super(enabled: true, baseUrl: 'https://speech.invalid');
  final paths = <String>[];
  int requests = 0;
  bool availableClip = true;
  @override
  Future<bool> playAsset(String path, bool Function() current, {bool scene = false}) async {
    paths.add(path);
    return availableClip && current();
  }
  @override
  Future<int> play(List<String> chunks, bool Function() current) async {
    requests++;
    return 0;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('device speech and fallback are defaults; explicit opt-out survives restart', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await PrefsService.create();
    expect(prefs.globalVoice, isFalse);
    expect(prefs.cloudSpeech, isFalse);
    await prefs.setCloudSpeech(true);
    expect((await PrefsService.create()).cloudSpeech, isTrue);
    await prefs.setCloudSpeech(false);
    expect((await PrefsService.create()).cloudSpeech, isFalse);
    await prefs.setCloudSpeech(true);
    expect(prefs.allowDeviceFallback, isTrue);
    await prefs.setDeviceFallback(false);
    expect((await PrefsService.create()).allowDeviceFallback, isFalse);
    await prefs.setDeviceFallback(true);
    expect((await PrefsService.create()).allowDeviceFallback, isTrue);
  });
  test('demo is clips-only, including on decode failure or expired selection', () async {
    final audio = _Samples();
    final tts = TtsService(neural: audio);
    for (final text in ['قدامك كرسي.', 'على يمينك باب.', 'على شمالك موبايل.']) {
      expect(await tts.playExample(text, () => true), isTrue);
    }
    expect(audio.paths.map((path) => path.split('/').last),
        ['scene_ahead_0.mp3','scene_right_6.mp3','scene_left_18.mp3']);
    audio.availableClip = false;
    expect(await tts.playExample('على يمينك باب.', () => true), isFalse);
    expect(await tts.playExample('نص مختلف', () => true), isFalse);
    expect(await tts.playExample('قدامك كرسي.', () => false), isFalse);
    expect(audio.requests, 0);
    expect(tts.lastError, isNull);
  });
  test('directional phrases match common punctuation but not compound warnings', () {
    expect(SceneClips.asset('علي يمينك، فيه باب!'), endsWith('right_6.mp3'));
    expect(SceneClips.asset('كرسي، قدامك.'), endsWith('ahead_0.mp3'));
    expect(SceneClips.asset('كرسي، قدامك؟'), isNull);
    expect(SceneClips.asset('كرسي، قدامك، وباب'), isNull);
    expect(SceneClips.asset('ممكن، على يمينك باب.'), isNull);
  });
}
