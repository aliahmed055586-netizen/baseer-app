@Tags(['live'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/voice/ai_action_router.dart';
import 'package:scribe_me_app/core/voice/voice_action.dart';

/// Live end-to-end check of the AI action router against the real endpoints.
///
/// This is deliberately a *live* test: the whole point of the router is that
/// natural Egyptian Arabic reaches the model and comes back as an action, and no
/// stub can prove that. It is skipped when no key is compiled in, so the offline
/// suite stays deterministic. Run it with:
///
///   flutter test test/live_ai_router_test.dart --dart-define=GEMINI_API_KEY=... \
///     --dart-define=GEMINI_MODEL=gemini-flash-lite-latest \
///     --dart-define=VISION_BASE_URL=https://integrate.api.nvidia.com/v1 \
///     --dart-define=VISION_API_KEY=nvapi-... \
///     --dart-define=VISION_MODEL=nvidia/nemotron-3.5-super-vl-120b-a12b
const _geminiKey = String.fromEnvironment('GEMINI_API_KEY');
const _nvidiaKey = String.fromEnvironment('VISION_API_KEY');

/// The colloquial requests a real user says, with the actions they must become.
/// Each entry lists every acceptable answer: the model is allowed to pick either
/// half of a two-part request, but nothing outside the list.
final _cases = <String, Set<String>>{
  'عاوز أشغل وضع المشي دلوقتي': {'toggle_walking_mode'},
  'لخصلي الملف اللي مفتوح ده': {'summarize_document'},
  'افتح الصفحة التالتة في الملف': {'document_control'},
  'غيّر المحرك لـ انفيديا': {'set_vision_provider'},
  'وديني الإعدادات وجرب الاهتزاز': {'navigate', 'test_vibration'},
};

VoiceAppContext get _context => const VoiceAppContext(
      screen: 'home',
      hasDocument: true,
      pageCount: 5,
      currentPage: 1,
      walkingMode: false,
      visionProvider: 'auto',
    );

void main() {
  final gemini = _geminiKey.isEmpty ? null : _geminiKey;
  final nvidia = _nvidiaKey.isEmpty ? null : _nvidiaKey;

  group('live AI router — Gemini', skip: gemini == null ? 'no GEMINI_API_KEY' : false, () {
    _cases.forEach((phrase, acceptable) {      test('"$phrase"', () async {
        final vision = VisionService();
        vision.setPreference(VisionProviderPreference.gemini);
        final router = AiActionRouter(vision: vision);

        final action = await router.route(transcript: phrase, context: _context);

        expect(action, isNotNull, reason: 'no action came back for "$phrase"');
        expect(
          acceptable,
          contains(VoiceActionParser.wireName(action!.type)),
          reason: 'AI answered $action for "$phrase"',
        );
        // ignore: avoid_print
        print('[live] gemini "$phrase" -> $action');
      }, timeout: const Timeout(Duration(seconds: 60)));
    });

    test('a page number survives the round trip', () async {
      final vision = VisionService();
      vision.setPreference(VisionProviderPreference.gemini);
      final action = await AiActionRouter(vision: vision)
          .route(transcript: 'افتح الصفحة التالتة في الملف', context: _context);

      expect(action?.type, VoiceActionType.documentControl);
      expect(action?.control, 'goToPage');
      expect(action?.page, 3);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('a plain question is not turned into an action', () async {
      final vision = VisionService();
      vision.setPreference(VisionProviderPreference.gemini);
      final action = await AiActionRouter(vision: vision)
          .route(transcript: 'هو الجو النهاردة عامل ايه؟', context: _context);

      expect(action, isNotNull);
      expect(
        [VoiceActionType.answerQuestion, VoiceActionType.none, VoiceActionType.askVision],
        contains(action!.type),
        reason: 'a question must never become a state change',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('live AI router — NVIDIA NIM', skip: nvidia == null ? 'no VISION_API_KEY' : false, () {
    test('"شغّل وضع المشي" routes through the NVIDIA provider', () async {
      final vision = VisionService();
      vision.setPreference(VisionProviderPreference.nvidia);
      final router = AiActionRouter(vision: vision);

      final action = await router.route(
        transcript: 'شغّل وضع المشي',
        context: _context,
      );

      expect(action, isNotNull, reason: 'NVIDIA returned nothing usable');
      expect(action!.type, VoiceActionType.toggleWalkingMode);
      expect(action.enabled, isTrue);
      // ignore: avoid_print
      print('[live] nvidia "شغّل وضع المشي" -> $action');
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  test('the router is skipped entirely without keys', () {
    expect(gemini == null && nvidia == null, isFalse,
        reason: 'this file must be run with --dart-define keys');
  }, skip: (gemini == null && nvidia == null) ? 'no API keys supplied' : false);
}
