import 'package:scribe_me_app/core/services/tts_voice_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/egyptian_speech_chunker.dart';
import 'package:scribe_me_app/core/services/egyptian_speech_config.dart';

void main() {
  test('installed Egyptian dialect wins over a different listed voice', () {
    final choice = TtsVoiceSelector.pick([{'locale':'ar-SA','name':'network'}], ['ar_EG']);
    expect(choice?.localeId, 'ar-eg');
    expect(choice?.voice, isNull);
  });
  group('EgyptianSpeechChunker', () {
    test('empty text yields no chunks', () {
      expect(EgyptianSpeechChunker.split('   '), isEmpty);
    });

    test('splits on Arabic and ASCII sentence enders', () {
      const text = 'قدامك كرسي. على يمينك باب؟ خد بالك!';
      final chunks = EgyptianSpeechChunker.split(text);
      expect(chunks, hasLength(3));
      expect(chunks[0], 'قدامك كرسي.');
      expect(chunks[1], 'على يمينك باب؟');
      expect(chunks[2], 'خد بالك!');
    });

    test('no chunk is empty or repeated', () {
      const text = 'الطريق فاضي. الطريق فاضي. كمل على طول.';
      final chunks = EgyptianSpeechChunker.split(text);
      expect(chunks.where((c) => c.trim().isEmpty), isEmpty);
      // Identical sentences are legitimate repeats of the input; what must never
      // happen is a chunk appearing twice for one occurrence.
      expect(chunks.where((c) => c == 'الطريق فاضي.'), hasLength(2));
    });

    test('a very long sentence is capped at maxLength', () {
      final long = 'كلمة ' * 200;
      final chunks = EgyptianSpeechChunker.split(long, maxLength: 100);
      expect(chunks, isNotEmpty);
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(100));
      }
    });

    test('a tiny tail is merged into the previous chunk', () {
      final chunks = EgyptianSpeechChunker.split('جملة طويلة شوية. أيوه.');
      expect(chunks.last.contains('أيوه'), isTrue);
      expect(chunks, hasLength(1));
    });

    test('a sentence without punctuation is still a single chunk', () {
      final chunks = EgyptianSpeechChunker.split('السلام عليكم ورحمة الله');
      expect(chunks, hasLength(1));
    });
  });

  group('EgyptianSpeechConfig', () {
    test('male and female map to the Azure Egyptian voice ids', () {
      expect(EgyptianVoice.male.azureId, 'ar-EG-ShakirNeural');
      expect(EgyptianVoice.female.azureId, 'ar-EG-SalmaNeural');
    });

    test('fromPref falls back to male for unknown values', () {
      expect(EgyptianVoice.fromPref('nope'), EgyptianVoice.male);
      expect(EgyptianVoice.fromPref(null), EgyptianVoice.male);
      expect(EgyptianVoice.fromPref('female'), EgyptianVoice.female);
    });

    test('pace maps to Azure rate strings', () {
      expect(SpeechPace.slow.azureRate, '-12%');
      expect(SpeechPace.normal.azureRate, '0%');
      expect(SpeechPace.fast.azureRate, '+18%');
    });

    test('clarity adds a longer sentence pause and never shifts pitch', () {
      const clear = EgyptianSpeechConfig(prosody: ProsodyLevel.clear);
      const natural = EgyptianSpeechConfig(prosody: ProsodyLevel.natural);
      expect(clear.sentencePause, '320ms');
      expect(natural.sentencePause, '150ms');
      expect(clear.pitch, '0%');
    });

    test('copyWith keeps untouched fields and equality is value-based', () {
      const base = EgyptianSpeechConfig();
      final female = base.copyWith(voice: EgyptianVoice.female);
      expect(female.voice, EgyptianVoice.female);
      expect(female.pace, base.pace);
      expect(female, isNot(base));
      expect(female, EgyptianSpeechConfig(voice: EgyptianVoice.female));
    });
  });
}
