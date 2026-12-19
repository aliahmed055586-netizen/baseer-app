import '../services/app_logger.dart';
import '../services/vision_service.dart';
import 'voice_action.dart';

/// Turns a natural spoken request into a [VoiceAction] using the cloud AI.
///
/// The deterministic [AppVoiceParser] stays in place for offline use and for the
/// urgent stop path; this router is what makes "شغّل وضع المشي" or "روح الصفحة
/// التالتة" work without anyone having anticipated the exact wording.
class AiActionRouter {
  AiActionRouter({required VisionService vision}) : _vision = vision;

  final VisionService _vision;

  int _routed = 0;
  int _failed = 0;

  int get routedCount => _routed;
  int get failedCount => _failed;

  /// Builds the instruction: schema + live context + the user's exact words.
  static String buildPrompt({
    required String transcript,
    required VoiceAppContext context,
  }) =>
      'أنت موجّه أوامر لتطبيق "بصير" لمساعدة المكفوفين. مهمتك تحويل كلام المستخدم العربي '
      'الطبيعي إلى أمر واحد داخل التطبيق. افهم اللهجة المصرية: وديني يعني افتح، '
      'ووريني اللي قصادي سؤال عن الكاميرا، واقراهولي يعتمد على الشاشة الحالية. '
      'لو الطلب مش واضح ما تخمنش إجراء.\n\n'
      '${VoiceActionParser.schemaAr}\n'
      'حالة التطبيق الآن: ${context.toArabicSummary()}\n'
      'بيانات الحالة: ${context.toJson()}\n\n'
      'كلام المستخدم: "$transcript"\n'
      'أجب بكائن JSON فقط.';

  /// Returns null when the AI is unreachable or unusable, so the caller can fall
  /// back to the deterministic parser.
  Future<VoiceAction?> route({
    required String transcript,
    required VoiceAppContext context,
  }) async {
    final prompt = buildPrompt(transcript: transcript, context: context);
    final reply = await _vision.completeText(prompt, maxTokens: 300);
    if (reply == null || reply.trim().isEmpty) {
      _failed++;
      AppLogger.instance.log('voice', 'AI router got no reply — falling back to keywords');
      return null;
    }
    final action = VoiceActionParser.parse(reply);
    if (action == null) {
      _failed++;
      AppLogger.instance.log('voice', 'AI router reply unusable');
      return null;
    }
    _routed++;
    AppLogger.instance.log('voice', 'AI action: ${action.type.name}');
    return action;
  }
}
