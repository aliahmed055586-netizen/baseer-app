import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/azure_tts_player.dart';
import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/tts_voice_selector.dart';
import 'package:scribe_me_app/core/services/voice_ui_service.dart';
import 'package:scribe_me_app/core/voice/global_voice_controller.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text/speech_recognition_error.dart';

class _Android implements SpeechToText {
  late Function status;
  late Function error;
  int opens = 0;
  SpeechListenOptions? options;
  bool silent = false;

  @override
  dynamic noSuchMethod(Invocation call) {
    final args = call.namedArguments;
    switch (call.memberName) {
      case #initialize:
        status = args[#onStatus] as Function;
        error = args[#onError] as Function;
        return Future<bool>.value(true);
      case #locales:
        return Future.value([LocaleName('en_US', 'English')]);
      case #listen:
        options = args[#listenOptions] as SpeechListenOptions;
        opens++;
        if (!silent) status('listening');
        return Future<void>.value();
      case #cancel:
        return Future<void>.value();
      default:
        return super.noSuchMethod(call);
    }
  }
}

class _SlowSpeech extends AzureTtsPlayer {
  _SlowSpeech() : super(enabled: true, baseUrl: 'https://speech.invalid');
  final ready = Completer<void>();
  @override
  Future<int> play(List<String> chunks, bool Function() current) async {
    await ready.future;
    return current() ? chunks.length : 0;
  }
}

void main() {
  testWidgets('single command never auto-reopens on silence, errors or timeout', (tester) async {
    final engine = _Android();
    final service = SpeechService(recognizer: engine);
    await service.listenOnce();
    engine.status('notListening');
    engine.status('done');
    await tester.pump(const Duration(seconds: 5));
    expect(engine.opens, 1);
    expect(service.keepAlive, isFalse);
    await service.listenOnce();
    engine.error(SpeechRecognitionError('error_no_match', true));
    await tester.pump(const Duration(seconds: 5));
    expect(engine.opens, 2);
    await service.listenOnce();
    await tester.pump(const Duration(seconds: 15));
    expect(service.isListening, isFalse);
    expect(engine.opens, 3);
    await service.dispose();
  });

  testWidgets('a healthy automatic session is not recycled after 25 seconds', (tester) async {
    final engine = _Android();
    final service = SpeechService(recognizer: engine);
    await service.listen();
    await tester.pump(const Duration(seconds: 45));
    expect(service.isListening, isTrue);
    expect(engine.opens, 1);
    await service.dispose();
  });

  testWidgets('stopping in a reconnect gap cancels the pending restart', (tester) async {
    final engine = _Android();
    final service = SpeechService(recognizer: engine);
    final controller = GlobalVoiceController(stt: service, voice: VoiceUiService());
    await controller.start();
    engine.status('done');
    await controller.toggle();
    await tester.pump(const Duration(seconds: 5));
    expect(engine.opens, 1);
    expect(controller.enabled, isFalse);
    await service.dispose();
  });

  testWidgets('Android silence and network errors recover, denial does not', (tester) async {
    final engine = _Android();
    final service = SpeechService(recognizer: engine);
    await service.listen();
    expect(engine.options!.localeId, 'ar_EG');
    expect(engine.options!.pauseFor, isNull);
    expect(service.isListening, isTrue);
    engine.status('notListening');
    engine.status('done');
    await tester.pump(const Duration(milliseconds: 450));
    expect(engine.opens, 2);
    engine.error(SpeechRecognitionError('error_network', true));
    await tester.pump(const Duration(seconds: 4));
    expect(engine.opens, 3);
    engine.error(SpeechRecognitionError('error_permission', true));
    await tester.pump(const Duration(seconds: 6));
    expect(engine.opens, 3);
    expect(service.keepAlive, isFalse);
    await service.dispose();
  });

  testWidgets('missing listening callback recovers without reopening after stop', (tester) async {
    final engine = _Android()..silent = true;
    final service = SpeechService(recognizer: engine);
    await service.listen();
    expect(service.isListening, isFalse);
    engine.silent = false;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 500));
    expect(engine.opens, 2);
    expect(service.isListening, isTrue);
    await service.stop();
    await tester.pump(const Duration(seconds: 30));
    expect(engine.opens, 2);
  });

  testWidgets('pending synthesis is not echo; a camera command still works', (tester) async {
    final cloud = _SlowSpeech();
    final tts = TtsService(neural: cloud);
    final controller = GlobalVoiceController(stt: SpeechService(recognizer: _Android()),
      voice: VoiceUiService(tts: tts), ttsSpeaking: tts.audible);
    var camera = false;
    controller.onCamera = (active) async { camera = active; };
    await controller.start();
    final pending = tts.speak('وصف الصورة');
    expect(tts.speaking.value, isTrue);
    expect(tts.audible.value, isFalse);
    controller.handleRecognisedForTest('افتح الكاميرا');
    expect(camera, isTrue);
    cloud.playback!(true);
    controller.handleRecognisedForTest('اقفل الكاميرا');
    expect(camera, isTrue);
    cloud.ready.complete();
    await pending;
    expect(tts.audible.value, isFalse);
    await controller.stop();
  });

  test('installed regional voice beats a network-only Egyptian entry', () {
    final choice = TtsVoiceSelector.pick([
      {'name': 'ar-eg-network', 'locale': 'ar-EG', 'network_required': true},
      {'name': 'installed', 'locale': 'ar-SA', 'network_required': false},
    ], ['ar-EG', 'ar-SA']);
    expect(choice!.voiceName, 'installed');
  });

  test('prefer local Egyptian fallback and bound short clip stalls', () {
    final voice = TtsVoiceSelector.pick([
      {'name':'ar-eg-network', 'locale':'ar-EG'},
      {'name':'ar-eg-local', 'locale':'ar-EG'},
    ], ['ar-EG']);
    expect(voice!.voiceName, 'ar-eg-local');
    expect(AzureTtsPlayer.playbackLimit(const Duration(seconds: 1), 1),
        const Duration(seconds: 3));
  });
}
