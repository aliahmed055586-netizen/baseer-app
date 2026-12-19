import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/scene_clips.dart';
import 'package:scribe_me_app/core/services/azure_tts_player.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';

class _Audio extends AzureTtsPlayer {
  _Audio() : super(baseUrl: 'https://speech.invalid', enabled: true);
  final clips = <String>[];
  final requests = <String>[];
  @override
  Future<bool> playAsset(String path, bool Function() current, {bool scene = false}) async {
    clips.add(path);
    return current();
  }
  @override
  Future<int> play(List<String> chunks, bool Function() current) async {
    requests.addAll(chunks);
    return chunks.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('all distinct scene recordings exist and preserve directions', () {
    final paths = <String>{};
    for (final noun in SceneClips.objects) {
      for (final side in ['', 'على يمينك', 'على شمالك', 'قدامك']) {
        final path = SceneClips.asset('$side $noun.')!;
        expect(SceneClips.asset('فيه $noun $side'.trim()), path);
        paths.add(path);
      }
    }
    for (final text in SceneClips.messages.keys) {
      paths.add(SceneClips.asset(text)!);
    }
    expect(paths, hasLength(490));
    for (final path in paths) {
      expect(File(path).lengthSync(), greaterThan(1000), reason: path);
    }
    expect(SceneClips.asset('علي يمينك كرسي؟'), isNull);
    expect(SceneClips.asset('كُرسي على يمينك'), endsWith('right_0.mp3'));
    expect(SceneClips.asset('على شمالك كرسي'), endsWith('left_0.mp3'));
  });
  test('never discard uncertainty, movement, multiplicity, danger or negation', () {
    for (final line in ['مفيش كرسي قدامك', 'ممكن يكون فيه شخص في الصورة.',
      'على يمينك باب نص مفتوح', 'قدامك سلم نازل مكسور', 'قدامك كرسي وباب',
      'قدامك كرسي؟', 'عربية جاية من يمينك', 'مش واضح', 'احترس، قدامك حفرة']) {
      expect(SceneClips.asset(line), isNull, reason: line);
    }
  });
  test('live clips bypass synthesis; arbitrary document content does not', () async {
    final audio = _Audio();
    final tts = TtsService(neural: audio);
    const text = 'قدامك كرسي.';
    expect(await tts.speakWhileCurrent(text, liveScene: true, localOnly: true), isTrue);
    expect(audio.clips.single, endsWith('ahead_0.mp3'));
    expect(audio.requests, isEmpty);
    expect(await tts.speakWhileCurrent(text, liveScene: true, valid: () => false), isFalse);
    expect(await tts.speak(text), isTrue);
    expect(audio.requests, [text]);
    expect(audio.clips, hasLength(1));
  });
}
