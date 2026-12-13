import 'dart:convert';

import '../services/app_logger.dart';
import '../services/voice_intent.dart';

/// The actions the AI may ask the app to perform.
///
/// This is the *contract* with the model: the schema below is sent verbatim in the
/// prompt, and [VoiceActionParser] accepts nothing outside it. A model that
/// invents an action gets `null`, and the caller falls back to the deterministic
/// parser rather than running something unintended.
enum VoiceActionType {
  navigate,
  toggleWalkingMode,
  setVisionProvider,
  testVibration,
  uploadPdf,
  uploadImage,
  documentControl,
  summarizeDocument,
  askVision,
  answerQuestion,

  /// The model decided this was not an app action (a plain question).
  none,
}

class VoiceAction {
  const VoiceAction({
    required this.type,
    this.screen,
    this.enabled,
    this.provider,
    this.control,
    this.page,
    this.question,
    this.reason,
  });

  final VoiceActionType type;

  /// For [VoiceActionType.navigate]: home | live | scan | history | settings | profile | glasses.
  final String? screen;

  /// For [VoiceActionType.toggleWalkingMode].
  final bool? enabled;

  /// For [VoiceActionType.setVisionProvider]: auto | gemini | nvidia | onDevice.
  final String? provider;

  /// For [VoiceActionType.documentControl]: read | stop | nextPage | previousPage | goToPage.
  final String? control;
  final int? page;

  final String? question;
  final String? reason;

  bool get isNoop => type == VoiceActionType.none;

  @override
  String toString() => 'VoiceAction(${type.name}'
      '${screen != null ? ', screen=$screen' : ''}'
      '${enabled != null ? ', enabled=$enabled' : ''}'
      '${provider != null ? ', provider=$provider' : ''}'
      '${control != null ? ', control=$control' : ''}'
      '${page != null ? ', page=$page' : ''}'
      '${question != null ? ', q=$question' : ''})';
}

/// A snapshot of the app, sent with every request so the model can resolve "ده",
/// "هنا" and "شغّله" without guessing.
class VoiceAppContext {
  const VoiceAppContext({
    required this.screen,
    required this.hasDocument,
    required this.pageCount,
    required this.currentPage,
    required this.walkingMode,
    required this.visionProvider,
    this.documentTitle,
  });

  final String screen;
  final bool hasDocument;
  final int pageCount;
  final int currentPage;
  final bool walkingMode;
  final String visionProvider;
  final String? documentTitle;

  Map<String, Object?> toJson() => {
        'screen': screen,
        'document_loaded': hasDocument,
        'document_title': documentTitle,
        'page_count': pageCount,
        'current_page': currentPage,
        'walking_mode': walkingMode,
        'vision_provider': visionProvider,
      };

  /// A blind user's requests are full of pronouns; naming the current state in
  /// Arabic keeps the model oriented even when it ignores the JSON fields.
  String toArabicSummary() {
    final parts = <String>['الشاشة الحالية: $screen'];
    parts.add(hasDocument
        ? 'يوجد مستند مفتوح${documentTitle == null ? '' : ' باسم $documentTitle'} '
            'عدد صفحاته $pageCount والصفحة الحالية $currentPage'
        : 'لا يوجد مستند مفتوح');
    parts.add(walkingMode ? 'وضع المشي مفعّل' : 'وضع المشي متوقف');
    parts.add('محرّك الرؤية الحالي: $visionProvider');
    return parts.join('. ');
  }
}

/// Parses the model's JSON answer into a [VoiceAction].
///
/// Pure and strict: only known actions with valid arguments survive, so a
/// hallucinated instruction can never reach a cubit.
class VoiceActionParser {
  VoiceActionParser._();

  static const Set<String> screens = {
    'home', 'live', 'scan', 'history', 'settings', 'profile', 'glasses',
  };

  static const Set<String> providers = {'auto', 'gemini', 'nvidia', 'onDevice'};

  static const Set<String> controls = {
    'read', 'stop', 'nextPage', 'previousPage', 'goToPage',
  };

  /// The snake_case name the model uses, so logs and tests share one vocabulary and
  /// an assertion can compare against the same string the prompt taught it.
  static String wireName(VoiceActionType type) => switch (type) {
        VoiceActionType.navigate => 'navigate',
        VoiceActionType.toggleWalkingMode => 'toggle_walking_mode',
        VoiceActionType.setVisionProvider => 'set_vision_provider',
        VoiceActionType.testVibration => 'test_vibration',
        VoiceActionType.uploadPdf => 'upload_pdf',
        VoiceActionType.uploadImage => 'upload_image',
        VoiceActionType.documentControl => 'document_control',
        VoiceActionType.summarizeDocument => 'summarize_document',
        VoiceActionType.askVision => 'ask_vision',
        VoiceActionType.answerQuestion => 'answer_question',
        VoiceActionType.none => 'none',
      };

  /// Every action name the prompt advertises.
  static const List<String> actionNames = [
    'navigate',
    'toggle_walking_mode',
    'set_vision_provider',
    'test_vibration',
    'upload_pdf',
    'upload_image',
    'document_control',
    'summarize_document',
    'ask_vision',
    'answer_question',
    'none',
  ];

  /// The instruction block handed to the model (kept next to the parser so the
  /// schema and its validator cannot drift apart).
  static const String schemaAr = '''
أجب بكائن JSON واحد فقط، بلا شرح وبلا نص خارج JSON.
المفاتيح المسموحة:
{"action":"navigate","screen":"home|live|scan|history|settings|profile|glasses"}
{"action":"toggle_walking_mode","enabled":true|false}
{"action":"set_vision_provider","provider":"auto|gemini|nvidia|onDevice"}
{"action":"test_vibration"}
{"action":"upload_pdf"}
{"action":"upload_image"}
{"action":"document_control","control":"read|stop|nextPage|previousPage|goToPage","page":رقم}
{"action":"summarize_document"}
{"action":"ask_vision","question":"سؤال المستخدم كما هو"}
{"action":"answer_question","question":"سؤال المستخدم كما هو"}
{"action":"none"}
قواعد: استخدم none إذا لم يكن الطلب أمراً داخل التطبيق. لا تنفّذ أمراً غير مذكور أعلاه.
أمثلة: "شغّل وضع المشي" -> {"action":"toggle_walking_mode","enabled":true}
"روح الصفحة التالتة" -> {"action":"document_control","control":"goToPage","page":3}
"لخّصلي الملف ده" -> {"action":"summarize_document"}
"غيّر المحرك لـ NVIDIA" -> {"action":"set_vision_provider","provider":"nvidia"}
"افتح الإعدادات واختبر الاهتزاز" -> {"action":"test_vibration"}
''';

  /// Extracts the first JSON object from a model reply, tolerating the code
  /// fences and prose the models add even when told not to.
  static String? extractJson(String raw) {
    final fenced = RegExp(r'```(?:json)?\s*(\{[\s\S]*?\})\s*```').firstMatch(raw);
    if (fenced != null) return fenced.group(1);
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    return raw.substring(start, end + 1);
  }

  static bool _asBool(Object? value) {
    if (value is bool) return value;
    if (value is String) return value.toLowerCase() == 'true';
    if (value is num) return value != 0;
    return false;
  }

  /// Returns null when the reply is unusable — the caller then falls back to the
  /// deterministic parser.
  static VoiceAction? parse(String raw) {
    final json = extractJson(raw);
    if (json == null) {
      AppLogger.instance.log('voice', 'AI reply had no JSON object');
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException catch (e) {
      AppLogger.instance.log('voice', 'AI reply was not valid JSON: $e');
      return null;
    }
    if (decoded is! Map) return null;
    final map = decoded.cast<Object?, Object?>();
    final name = (map['action'] ?? map['type'] ?? '').toString().trim();
    final question = map['question']?.toString();
    final reason = map['reason']?.toString();

    switch (name) {
      case 'navigate':
        final screen = map['screen']?.toString();
        if (screen == null || !screens.contains(screen)) {
          AppLogger.instance.log('voice', 'AI navigate to unknown screen "$screen"');
          return null;
        }
        return VoiceAction(type: VoiceActionType.navigate, screen: screen, reason: reason);
      case 'toggle_walking_mode':
        return VoiceAction(
          type: VoiceActionType.toggleWalkingMode,
          enabled: _asBool(map['enabled'] ?? true),
          reason: reason,
        );
      case 'set_vision_provider':
        final provider = map['provider']?.toString();
        if (provider == null || !providers.contains(provider)) {
          AppLogger.instance.log('voice', 'AI set unknown provider "$provider"');
          return null;
        }
        return VoiceAction(
          type: VoiceActionType.setVisionProvider,
          provider: provider,
          reason: reason,
        );
      case 'test_vibration':
        return VoiceAction(type: VoiceActionType.testVibration, reason: reason);
      case 'upload_pdf':
        return VoiceAction(type: VoiceActionType.uploadPdf, reason: reason);
      case 'upload_image':
        return VoiceAction(type: VoiceActionType.uploadImage, reason: reason);
      case 'document_control':
        final control = map['control']?.toString();
        if (control == null || !controls.contains(control)) {
          AppLogger.instance.log('voice', 'AI document_control with unknown control "$control"');
          return null;
        }
        final page = map['page'];
        return VoiceAction(
          type: VoiceActionType.documentControl,
          control: control,
          page: page is num ? page.toInt() : (page is String ? int.tryParse(page) : null),
          reason: reason,
        );
      case 'summarize_document':
        return VoiceAction(type: VoiceActionType.summarizeDocument, reason: reason);
      case 'ask_vision':
        return VoiceAction(
          type: VoiceActionType.askVision,
          question: (question ?? '').trim(),
          reason: reason,
        );
      case 'answer_question':
        return VoiceAction(
          type: VoiceActionType.answerQuestion,
          question: (question ?? '').trim(),
          reason: reason,
        );
      case 'none':
        return VoiceAction(type: VoiceActionType.none, reason: reason);
      default:
        AppLogger.instance.log('voice', 'AI proposed an unknown action "$name"');
        return null;
    }
  }

  /// The instant, offline path: urgent interruption words never wait for a model.
  ///
  /// Kept separate from the AI on purpose — "توقف" must cut the voice off in
  /// milliseconds, and a network round trip (or a model that mislabels it) would
  /// make the one command a blind user needs most the slowest one.
  static bool isUrgentStop(String transcript) =>
      VoiceIntentParser.isUrgentStop(transcript);
}
