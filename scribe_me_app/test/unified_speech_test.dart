import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/azure_tts_player.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';

class _DelayedVoice extends AzureTtsPlayer {
  _DelayedVoice() : super(baseUrl: 'https://speech.invalid', enabled: true);
  final ready = Completer<void>();
  final heard = <String>[];
  int cancelled = 0;

  @override
  Future<int> play(List<String> chunks, bool Function() current) async {
    await ready.future;
    if (!current()) return 0;
    heard.addAll(chunks);
    return chunks.length;
  }

  @override
  Future<void> stop() async {
    cancelled++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('requires an HTTPS endpoint and consent', () {
    expect(
      AzureTtsPlayer(baseUrl: 'https://speech.invalid').available,
      isFalse,
    );
    for (final url in [
      '',
      'http://speech.invalid',
      'https://a:b@speech.invalid',
      'https://speech.invalid/?key=x',
    ]) {
      expect(AzureTtsPlayer(baseUrl: url, enabled: true).available, isFalse);
    }
  });

  test(
    'stop while synthesizing cannot restart through the device fallback',
    () async {
      final cloud = _DelayedVoice();
      final tts = TtsService(neural: cloud);
      final pending = tts.speak('رسالة قديمة', localeCode: 'ar');
      expect(tts.speaking.value, isTrue);
      await tts.stop();
      cloud.ready.complete();
      expect(await pending, isFalse);
      expect(cloud.cancelled, 1);
      expect(cloud.heard, isEmpty);
      expect(tts.spokenUtterances, 0);
      expect(tts.speaking.value, isFalse);
    },
  );

  test(
    'a newer announcement wins even if the old synthesis finishes later',
    () async {
      final cloud = _DelayedVoice();
      final tts = TtsService(neural: cloud);
      final first = tts.speak('رسالة قديمة');
      final second = tts.announce('رسالة جديدة');
      cloud.ready.complete();
      expect(await first, isFalse);
      expect(await second, isTrue);
      expect(cloud.heard, ['رسالة جديدة']);
      expect(tts.speaking.value, isFalse);
    },
  );

  test('a scene may expire during cloud synthesis', () async {
    final cloud = _DelayedVoice();
    final tts = TtsService(neural: cloud);
    var valid = true;
    final pending = tts.speakWhileCurrent('وصف', valid: () => valid);
    valid = false;
    cloud.ready.complete();
    expect(await pending, isFalse);
    expect(cloud.heard, isEmpty);
  });
}
