import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:google_mlkit_image_labeling/google_mlkit_image_labeling.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'app_logger.dart';

/// Downscales and re-encodes a camera frame for upload.
///
/// Runs in a background isolate (`compute`) — decoding a 720p JPEG on the UI
/// isolate is visible jank in the viewfinder. The longest edge is capped (not the
/// width) so a portrait frame is scaled too, EXIF orientation is baked first so a
/// rotated frame is not sent sideways, and quality 85 keeps small objects and
/// printed text readable for the model while staying ~40-60 KB. It never fails
/// the capture: on any error the original bytes go through.
Uint8List compressFrameForUpload(Uint8List jpeg, {int maxDimension = 1280, int quality = 85}) {
  try {
    final decoded = img.decodeImage(jpeg);
    if (decoded == null) return jpeg;
    // bakeOrientation: a portrait shot arrives sideways otherwise, and the model
    // then describes a rotated scene ("chair on the ceiling").
    var frame = img.bakeOrientation(decoded);
    final longest = frame.width > frame.height ? frame.width : frame.height;
    if (longest > maxDimension) {
      frame = frame.width >= frame.height
          ? img.copyResize(frame, width: maxDimension, interpolation: img.Interpolation.linear)
          : img.copyResize(frame, height: maxDimension, interpolation: img.Interpolation.linear);
    }
    return Uint8List.fromList(img.encodeJpg(frame, quality: quality));
  } on Object {
    return jpeg;
  }
}

/// How close the hazard in a Walking Mode frame is.
enum ProximityLevel { none, near, close }

/// Where a description came from, so callers can be honest about the source.
enum VisionSource { remote, onDevice, unavailable }

/// One analysed frame.
class VisionDescription {
  const VisionDescription({
    this.text,
    required this.source,
    this.labels = const [],
    this.note,
    this.proximity = ProximityLevel.none,
  });

  /// The 1-2 sentence description to speak. Null when nothing usable came back.
  final String? text;
  final VisionSource source;

  /// Raw detector labels (on-device path) — kept for logging/QA.
  final List<String> labels;

  /// Why there is no text, or any status worth surfacing.
  final String? note;

  /// Walking Mode severity, parsed from the model's `[PROXIMITY: …]` tag (and
  /// stripped out of [text] so it is never spoken).
  final ProximityLevel proximity;

  bool get hasText => text != null && text!.trim().isNotEmpty;
}

/// One object found by the on-device detector, with its box as fractions of
/// the frame (0..1). The box is what a label-only detector lacks: it gives
/// *where* (left/ahead/right) and a rough *how far* (box height), which is
/// what a blind user walking toward something actually needs.
class DetectedObject {
  const DetectedObject({
    required this.label,
    required this.confidence,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  /// ML Kit category label, e.g. 'Car', 'Person' (title case as returned).
  final String label;
  final double confidence;

  /// Bounding box as fractions of frame width/height.
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get centerX => (left + right) / 2;
  double get heightFraction => (bottom - top).clamp(0, 1).toDouble();
  double get areaFraction => ((right - left) * (bottom - top)).clamp(0, 1).toDouble();

  /// Where the object sits relative to the person carrying the phone.
  String get directionAr {
    if (centerX < 0.38) return 'على شمالك';
    if (centerX > 0.62) return 'على يمينك';
    return 'قدامك';
  }

  String get directionEn {
    if (centerX < 0.38) return 'on your left';
    if (centerX > 0.62) return 'on your right';
    return 'ahead of you';
  }

  /// Distance estimate from box height: a close object's box fills much of
  /// the frame height, a far one's is a sliver. Heuristic, honestly labelled
  /// as approximate ("على بعد خطوتين" is guidance, not measurement).
  ProximityLevel get proximity {
    final h = heightFraction;
    if (h >= 0.45) return ProximityLevel.close;
    if (h >= 0.2) return ProximityLevel.near;
    return ProximityLevel.none;
  }

  String get proximityAr => switch (proximity) {
        ProximityLevel.close => 'قريب أوي',
        ProximityLevel.near => 'على بعد خطوتين',
        ProximityLevel.none => 'بعيد شوية',
      };

  /// Egyptian label for speech. ML Kit answers in English categories; an
  /// Egyptian voice reading "Car" is useless, so the common categories map
  /// to the words a user would actually say.
  String get labelAr => _egyptianObjectLabels[label.toLowerCase()] ?? label;

  static const Map<String, String> _egyptianObjectLabels = {
    // The bundled ML Kit detector reports these five coarse categories.
    'fashion product': 'منتج موضة ولبس',
    'food': 'أكل أو حاجة تتاكل',
    'home good': 'حاجة من أدوات البيت',
    'place': 'مكان',
    'plant': 'نبات',
    // Specific labels (custom models / future detectors).
    'person': 'شخص',
    'car': 'عربية',
    'bicycle': 'عجلة',
    'motorcycle': 'موتوسيكل',
    'bus': 'أتوبيس',
    'truck': 'عربية نقل',
    'train': 'قطر',
    'boat': 'مركب',
    'dog': 'كلب',
    'cat': 'قة',
    'bird': 'عصفور',
    'chair': 'كرسي',
    'bottle': 'ازازة',
    'cup': 'كوباية',
    'book': 'كتاب',
    'cell phone': 'موبايل',
    'laptop': 'لابتوب',
    'backpack': 'شنطة ضهر',
    'umbrella': 'شمسية',
    'handbag': 'شنطة يد',
    'tie': 'كرافاتة',
    'suitcase': 'شنطة سفر',
    'skis': 'لوح تزلج',
    'snowboard': 'لوح تزلج',
    'surfboard': 'لوح ركمجة',
    'kite': 'طيارة ورق',
    'bench': 'مقعد',
    'traffic light': 'إشارة مرور',
    'fire hydrant': 'طفاية حريق',
    'stop sign': 'علامة قف',
    'parking meter': 'عداد ركن',
  };

  factory DetectedObject.fromMap(Map<dynamic, dynamic> map) {
    double numOf(Object? v) => v is num ? v.toDouble() : 0;
    return DetectedObject(
      label: (map['label'] ?? '').toString(),
      confidence: numOf(map['confidence']),
      left: numOf(map['left']),
      top: numOf(map['top']),
      right: numOf(map['right']),
      bottom: numOf(map['bottom']),
    );
  }

  @override
  String toString() =>
      'DetectedObject($label ${confidence.toStringAsFixed(2)} '
      '@$centerX h=$heightFraction ${proximity.name})';
}

/// Turns a camera frame into a short spoken description.
///
/// Two providers, tried in order:
///   1. a remote vision model (OpenAI-compatible chat-completions endpoint) when
///      a key is configured at build time —
///      `--dart-define=VISION_API_KEY=…`, `VISION_BASE_URL=…`, `VISION_MODEL=…`;
///   2. on-device Google ML Kit image labelling, which works offline and needs no
///      key. This is the path a fresh install uses, so the assistant never falls
///      back to repeating canned text.
/// Which vision backend the user wants. The settings selector exposes these as
/// تلقائي / الأسرع (Auto) · Gemini · NVIDIA NIM · على الجهاز.
enum VisionProviderPreference {
  /// Gemini → NVIDIA NIM (OpenAI-compatible) → on-device labels (the default).
  auto,

  /// Gemini only: a failure is surfaced instead of being papered over with labels.
  gemini,

  /// NVIDIA NIM (`integrate.api.nvidia.com`) only.
  ///
  /// Verified live with the supplied key: the vision catalogue is mostly
  /// unprovisioned for this account (phi-3-vision / neva-22b / kosmos-2 answer
  /// 404 "not found for account", llama-3.2-11b-vision is end-of-life), leaving
  /// `meta/llama-3.2-90b-vision-instruct` — accurate Arabic but ~57 s per frame,
  /// far too slow for a live assistant — and
  /// `nvidia/nemotron-3.5-super-vl-120b-a12b`, which answers in 3-14 s with good
  /// Arabic but is a *reasoning* model: it frequently spends the entire token
  /// budget in `reasoning_content` and returns empty `content`.
  nvidia,

  /// Never sends a frame off the device (on-device labelling only).
  onDevice,

  /// Groq only (Llama 4 Scout vision): the fast live-description engine.
  /// Measured sub-second time-to-first-token on Groq's hardware, which is
  /// what a walking blind user actually needs; a failure is surfaced instead
  /// of being papered over with on-device labels.
  groq,
}

class VisionService {
  VisionService({
    Dio? dio,
    String? apiKey,
    String? baseUrl,
    String? model,
    String? geminiKey,
    String? geminiModelName,
    String? groqKey,
    String? groqModelName,
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 45),
            )),
        _apiKey = apiKey ?? remoteApiKey,
        _baseUrl = baseUrl ?? remoteBaseUrl,
        _model = model ?? remoteModel,
        _geminiKey = geminiKey ?? geminiApiKey,
        _geminiModel = geminiModelName ?? geminiModel,
        _groqKey = groqKey ?? groqApiKey,
        _groqModel = groqModelName ?? groqModel;

  final Dio _dio;
  final String _apiKey;
  final String _baseUrl;
  final String _model;
  final String _geminiKey;
  final String _geminiModel;
  final String _groqKey;
  final String _groqModel;
  ImageLabeler? _labeler;
  bool _labelerUnavailable = false;
  int _analysedFrames = 0;

  /// Native on-device object detection (ObjectDetectionPlugin).
  static const MethodChannel _objectChannel =
      MethodChannel('com.scribe_me.object_detection');

  /// Minimum confidence for an on-device detection to be spoken. User-facing
  /// in Settings ("حساسية الكشف"): lower hears more (and more false alarms),
  /// higher stays quiet unless sure.
  double objectConfidence = 0.45;

  void setObjectConfidence(double value) {
    objectConfidence = value.clamp(0.3, 0.9).toDouble();
    AppLogger.instance.log('vision', 'detector confidence → $objectConfidence');
  }

  static const String remoteBaseUrl = String.fromEnvironment('VISION_BASE_URL');
  static const String remoteApiKey = String.fromEnvironment('VISION_API_KEY');

  /// NVIDIA NIM vision model. Chosen from a live benchmark against a real Arabic
  /// frame: `nvidia/nemotron-3.5-super-vl-120b-a12b` answered in 3-14 s and read
  /// Arabic UI text correctly, while `meta/llama-3.2-90b-vision-instruct` took
  /// ~57 s and the 11b vision model is end-of-life.
  static const String remoteModel = String.fromEnvironment(
    'VISION_MODEL',
    defaultValue: 'nvidia/nemotron-3.5-super-vl-120b-a12b',
  );

  /// Google AI Studio key, injected at build time:
  /// `--dart-define=GEMINI_API_KEY=…` (never committed to source).
  static const String geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');

  /// Measured on a real 640 px frame: `gemini-flash-lite-latest` answered in
  /// ~3.2 s, `gemini-3.1-flash-lite` in ~4.8 s, while `gemini-3.8-flash` took
  /// ~39 s — too slow for a live assistant. The big models also spend
  /// "thinking" tokens out of `maxOutputTokens`, which truncated sentences.
  static const String geminiModel = String.fromEnvironment(
    'GEMINI_MODEL',
    defaultValue: 'gemini-flash-lite-latest',
  );

  /// Groq key, injected at build time: `--dart-define=GROQ_API_KEY=…`
  /// (never committed to source). Groq serves Llama 4 Scout vision on its
  /// own LPU hardware — time-to-first-token is measured in the low hundreds
  /// of milliseconds, against 3–14 s for the reasoning NVIDIA model — which
  /// is the difference between describing a hazard before the next step and
  /// describing it after.
  static const String groqApiKey = String.fromEnvironment('GROQ_API_KEY');

  static const String groqModel = String.fromEnvironment(
    'GROQ_MODEL',
    defaultValue: 'meta-llama/llama-4-scout-17b-16e-instruct',
  );

  static const String groqBaseUrl = 'https://api.groq.com/openai/v1';

  /// True when a Groq key was configured (build-time or injected).
  bool get groqConfigured => _groqKey.isNotEmpty;

  /// The scene prompt. Egyptian colloquial is not a nicety here: the answer is read
  /// aloud, and MSA read by an Egyptian voice sounds like a different person than
  /// the one the user talks to.
  ///
  /// Tuned for latency as well as clarity: one short sentence, nearest hazard
  /// first, no preamble, no restating what the camera obviously is. Every extra
  /// clause is extra generated tokens before the user hears anything.
  static const String geminiPromptAr =
      'أنت عين شخص كفيف مصري شايف المشهد من كاميرته دلوقتي. اتكلم بالعامية المصرية البسيطة '
      'بس، كأنك صاحبه اللي ماشي معاه. جملة قصيرة واحدة (أو اتنين لو فيه خطرين) فيها: '
      '1) أول حاجة تهمه: عائق أو شخص أو سلم أو حاجة متحركة، بجهتها (يمين، شمال، قصادك) '
      'وقربها (قريب أوي، على خطوتين، بعيد). '
      '2) لو فيه نص واضح أو اسم منتج باين، اقراه في نفس الجملة. '
      'ابدأ بالمهم على طول، من غير مقدمات ولا "الصورة فيها"، ومتقولش حاجة مش شايفها. '
      'أمثلة: "قدامك كرسي على يمينك، خلي بالك" — "الطريق فاضي قدامك، كمل على طول" — '
      '"فيه شنطة على شمالك على بعد خطوتين".';

  /// Walking Mode: mobility safety only — hazards, stairs, obstacles, and a
  /// `[PROXIMITY: …]` severity tag the app turns into a chime + short warning.
  /// Walking Mode: mobility safety only — hazards, stairs, obstacles, and a
  /// `[PROXIMITY: …]` severity tag the app turns into a chime + short warning.
  ///
  /// The warning must land before the user's next step, which is why the register is
  /// blunt colloquial and the length is capped in words, not sentences.
  static const String geminiWalkingPromptAr =
      'أنت مرشد حركة وأمان لحظي لشخص كفيف مصري ماشي أو نازل سلم. ركّز بس على مخاطر '
      'الحركة: السلالم (طلوع أو نزول)، الحفر، الأبواب، الحيطة، أو الناس والعوائق اللي '
      'في طريقه. ابدأ ردك دايماً بواحد من الوسوم دي حسب المسافة: '
      '[PROXIMITY: CLOSE] لو العائق أو السلم قريب جداً (أقل من متر)، '
      '[PROXIMITY: NEAR] لو على مسافة متوسطة (من متر لمترين ونص)، أو '
      '[PROXIMITY: NONE] لو الطريق آمن. بعد الوسم اكتب تنبيه قصير جداً بالعامية '
      'المصرية (أقل من 8 كلمات) يقول الخطر وجهته (يمين، شمال، قصادك على طول). '
      'أمثلة: "احترس، قدامك سلمة نازلة" — "شخص على شمالك، قريب أوي" — '
      '"قدامك سلمة على بعد خطوة" — "الطريق فاضي قدامك، كمل على طول".';

  /// Adds a stricter scene-explanation prompt for the on-demand "اشرح" command:
  /// the same scene, but the user asked for detail, so the answer must break the
  /// view into what is where (left / ahead / right), nearest first, and mention
  /// any readable text. Kept short enough to be spoken in one breath.
  static const String explainPromptAr =
      'أنت مساعد بصري لشخص كفيف مصري، والصورة مأخوذة دلوقتي من كاميرته. المستخدم طلب '
      'منك تشرح له اللي قدامه دلوقتي بالتفصيل، فاشرح المشهد بالعامية المصرية البسيطة: '
      'ابدأ بأهم حاجة قريبة منه، وبعدين قول إيه تاني موجود وكل حاجة على أنهي ناحية '
      '(شمالك، قصادك، يمينك) والمسافة لو تقدر تقدّرها (قريب أوي، على بعد خطوتين، بعيد). '
      'لو فيه نص مكتوب واضح اقرأه. خليك في 3 جمل قصار كتير، وما تخترعش حاجة مش شايفها.';

  /// True when a Google AI Studio key was configured (build-time or injected).
  bool get geminiConfigured => _geminiKey.isNotEmpty;

  /// OCR / question prompts. Both demand Arabic-only answers: the spoken channel
  /// is Arabic, so an English answer here would be read aloud by an Arabic voice.
  /// "اقرأ": the text matters, but a bare transcription is not what the user asked
  /// for — the context sentence is what makes it understandable.
  static const String ocrPromptAr =
      'اقرأ كل النص الظاهر في الصورة دي بالدقة. انقل النص زي ما هو بالحرف (عربي أو '
      'إنجليزي) مرتّب في سطور حسب ترتيبه في الصورة، واذكر العناوين والأرقام والأسعار '
      'زي ما هي بالظبط. ما تترجمش وما تعلّقش عليه، وبعد ما تخلص اكتب سطر واحد قصير '
      'بالعامية المصرية يقول ده إيه، بأسلوب: "الورقة اللي قدامك مكتوب فيها ..." '
      'أو "ده إيصار/فاتورة/لافتة". لو مفيش نص واضح قول: مفيش نص واضح قدامك.';

  static const String askPromptAr =
      'أنت مساعد بصري لشخص كفيف مصري، والصورة مأخوذة دلوقتي من كاميرته. جاوب على سؤال '
      'المستخدم بالعامية المصرية البسيطة بس، في جملة أو جملتين قصار، على أساس اللي شايفه '
      'في الصورة، واذكر الاتجاه (يمين، شمال، قصادك) والمسافة لو ده مفيد. '
      'مثال للأسلوب: "أيوه، الباب اللي قدامك على يمينك على بعد خطوتين".';

  /// Provider preference, settable from Settings (persisted by the caller).
  VisionProviderPreference get preference => _preference;
  void setPreference(VisionProviderPreference value) {
    if (_preference == value) return;
    _preference = value;
    AppLogger.instance.log('vision', 'provider preference → ${value.name}');
  }

  VisionProviderPreference _preference = VisionProviderPreference.auto;

  /// Asks a free-form question about the current frame — the user's own words,
  /// answered from what the camera sees.
  Future<VisionDescription> ask(
    Uint8List jpeg, {
    required String question,
    required bool arabic,
  }) =>
      _query(
        jpeg,
        prompt: '$askPromptAr\n\nسؤال المستخدم: "$question"',
        arabic: arabic,
        tag: 'ask',
      );

  /// On-demand detailed explanation of the current frame ("اشرح"): the same
  /// provider chain as [ask], but with the scene-explanation prompt and room for
  /// a three-sentence answer.
  Future<VisionDescription> explain(Uint8List jpeg, {bool arabic = true}) => _query(
        jpeg,
        prompt: explainPromptAr,
        arabic: arabic,
        tag: 'explain',
        maxTokens: 500,
      );

  /// Reads all visible text (OCR). Unlike [ask] there is no on-device fallback:
  /// ML Kit's image labeller cannot read text, and inventing a description here
  /// would be worse than saying nothing was read.
  Future<VisionDescription> readText(Uint8List jpeg) => _query(
        jpeg,
        prompt: ocrPromptAr,
        arabic: true,
        tag: 'ocr',
        allowOnDevice: false,
        maxTokens: 900,
      );

  /// Shared path for [ask] and [readText]: one frame, one prompt, the same
  /// provider chain and the same explicit failure reporting as [describe].
  Future<VisionDescription> _query(
    Uint8List jpeg, {
    required String prompt,
    required bool arabic,
    required String tag,
    bool allowOnDevice = true,
    int maxTokens = 700,
  }) async {
    if (jpeg.isEmpty) {
      return const VisionDescription(source: VisionSource.unavailable, note: 'empty_frame');
    }
    final frame = await _prepareFrame(jpeg);
    _analysedFrames++;

    final nvidiaOnly = _preference == VisionProviderPreference.nvidia;
    final groqOnly = _preference == VisionProviderPreference.groq;
    final offlineOnly = _preference == VisionProviderPreference.onDevice;

    if ((groqOnly || _preference == VisionProviderPreference.auto) && groqConfigured) {
      try {
        final text = await _describeWithGroq(
          frame,
          arabic: arabic,
          promptOverride: prompt,
          maxTokens: maxTokens,
        );
        if (text != null && text.trim().isNotEmpty) {
          AppLogger.instance.log('vision', '$tag groq($_groqModel): ${text.trim()}');
          return VisionDescription(text: text.trim(), source: VisionSource.remote);
        }
      } on DioException catch (e) {
        _logDioFailure(tag, e);
      } on Object catch (e) {
        AppLogger.instance.log('vision', '$tag groq failed: $e');
      }
      if (groqOnly) {
        return VisionDescription(source: VisionSource.unavailable, note: '${tag}_unavailable');
      }
    }

    if ((nvidiaOnly || _preference == VisionProviderPreference.auto) && remoteConfigured) {
      try {
        final text = await _describeRemotely(frame, arabic: arabic, promptOverride: prompt, maxTokens: maxTokens);
        if (text != null && text.trim().isNotEmpty) {
          AppLogger.instance.log('vision', '$tag remote($_model): ${text.trim()}');
          return VisionDescription(text: text.trim(), source: VisionSource.remote);
        }
      } on Object catch (e) {
        AppLogger.instance.log('vision', '$tag remote failed: $e');
      }
    }
    if (!nvidiaOnly && !groqOnly && !offlineOnly && !remoteConfigured && geminiConfigured) {
      try {
        final text = await _describeWithGemini(
          frame,
          arabic: arabic,
          promptOverride: prompt,
          maxTokens: maxTokens,
        );
        if (text != null && text.trim().isNotEmpty) {
          AppLogger.instance.log('vision', '$tag gemini($_geminiModel): ${text.trim()}');
          return VisionDescription(text: text.trim(), source: VisionSource.remote);
        }
        AppLogger.instance.log('vision', '$tag gemini returned no text');
      } on DioException catch (e) {
        _logDioFailure(tag, e);
      } on Object catch (e) {
        AppLogger.instance.log('vision', '$tag gemini failed: $e');
      }
    }
    if (allowOnDevice && _preference == VisionProviderPreference.auto) {
      return _describeOnDevice(frame, arabic: arabic);
    }
    // Never silent: the caller gets a reason it can speak.
    return VisionDescription(source: VisionSource.unavailable, note: '${tag}_unavailable');
  }

  /// Logs the exact HTTP failure — a silent fallback is indistinguishable from
  /// "the model works but is vague".
  void _logDioFailure(String tag, DioException e) {
    final status = e.response?.statusCode;
    final body = e.response?.data?.toString() ?? '';
    AppLogger.instance.log(
      'vision',
      '$tag HTTP error: type=${e.type.name} status=$status '
          '${status != null ? 'body=${body.length > 220 ? body.substring(0, 220) : body}' : 'message=${e.message}'}',
    );
  }

  /// True when a remote vision key was configured (build-time or injected).
  bool get remoteConfigured => _apiKey.isNotEmpty;

  int get analysedFrames => _analysedFrames;

  /// The exact instruction the model is given (also used to keep the on-device
  /// sentence in the same shape).
  static const String _systemPrompt =
      'Act as a real-time visual assistant for a blind person. Describe key '
      'objects, hazards, doorways, or people visible in the image concisely in '
      'natural Arabic (1-2 sentences maximum).';

  Future<VisionDescription> describe(
    Uint8List jpeg, {
    required bool arabic,
    bool walking = false,
  }) async {
    _analysedFrames++;
    if (jpeg.isEmpty) {
      return const VisionDescription(
        source: VisionSource.unavailable,
        note: 'empty_frame',
      );
    }
    final frame = await _prepareFrame(jpeg);
    // Provider preference applies to scene description too, not only to questions:
    // choosing "NVIDIA NIM" in Settings must not silently keep using Gemini.
    final nvidiaOnly = _preference == VisionProviderPreference.nvidia;
    final groqOnly = _preference == VisionProviderPreference.groq;
    final offlineOnly = _preference == VisionProviderPreference.onDevice;

    // Groq first in `auto`: it is the only engine fast enough for a live,
    // walking description, and it is only consulted when a key exists — an
    // unconfigured install behaves exactly as before.
    if ((groqOnly || _preference == VisionProviderPreference.auto) && groqConfigured) {
      try {
        final text = await _describeWithGroq(
          frame,
          arabic: arabic,
          walking: walking,
        );
        if (text != null && text.trim().isNotEmpty) {
          final (proximity, spoken) = parseProximity(text);
          AppLogger.instance.log(
            'vision',
            'groq($_groqModel)${walking ? ' [walking]' : ''} '
                'proximity=${proximity.name}: $spoken',
          );
          if (spoken.isEmpty) {
            return VisionDescription(
              source: VisionSource.remote,
              proximity: proximity,
              note: 'tag_only',
            );
          }
          return VisionDescription(
            text: spoken,
            source: VisionSource.remote,
            proximity: proximity,
          );
        }
      } on DioException catch (e) {
        _logDioFailure('groq', e);
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'groq failed: $e');
      }
      if (groqOnly) {
        // Explicit choice failed: say so instead of silently downgrading.
        return const VisionDescription(
          source: VisionSource.unavailable,
          note: 'groq_unavailable',
        );
      }
    }

    if ((nvidiaOnly || _preference == VisionProviderPreference.auto) && remoteConfigured) {
      try {
        // The same Arabic instruction Gemini gets: without it this path fell back
        // to an English system prompt and the model answered in English, which an
        // Arabic voice then read aloud. `arabic` alone never reached the model.
        final text = await _describeRemotely(
          frame,
          arabic: arabic,
          promptOverride: walking ? geminiWalkingPromptAr : geminiPromptAr,
        );
        if (text != null && text.trim().isNotEmpty) {
          final (proximity, spoken) = parseProximity(text);
          AppLogger.instance.log('vision', 'remote($_model): $spoken');
          if (spoken.isEmpty) {
            return VisionDescription(
              source: VisionSource.remote,
              proximity: proximity,
              note: 'tag_only',
            );
          }
          return VisionDescription(
            text: spoken,
            source: VisionSource.remote,
            proximity: proximity,
          );
        }
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'remote vision failed: $e — using on-device');
      }
    }
    if (!nvidiaOnly && !groqOnly && !offlineOnly && !remoteConfigured && geminiConfigured) {
      try {
        final text = await _describeWithGemini(frame, arabic: arabic, walking: walking);
        if (text != null && text.trim().isNotEmpty) {
          final (proximity, spoken) = parseProximity(text);
          AppLogger.instance.log(
            'vision',
            'gemini($_geminiModel)${walking ? ' [walking]' : ''} '
                'proximity=${proximity.name}: $spoken',
          );
          if (spoken.isEmpty) {
            // A bare tag with no warning still counts as "nothing to say".
            return VisionDescription(
              source: VisionSource.remote,
              proximity: proximity,
              note: 'tag_only',
            );
          }
          return VisionDescription(
            text: spoken,
            source: VisionSource.remote,
            proximity: proximity,
          );
        }
      } on DioException catch (e) {
        // Log the exact HTTP failure — a silent fallback to on-device labels was
        // indistinguishable from "Gemini works but is vague".
        final status = e.response?.statusCode;
        final body = e.response?.data?.toString() ?? '';
        AppLogger.instance.log(
          'vision',
          'gemini HTTP error: type=${e.type.name} status=$status '
              '${status != null ? 'body=${body.length > 220 ? body.substring(0, 220) : body}' : 'message=${e.message}'}',
        );
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'gemini failed: $e');
      }
    }
    if (offlineOnly || _preference == VisionProviderPreference.auto) {
      return _describeOnDevice(frame, arabic: arabic);
    }
    return VisionDescription(
      source: VisionSource.unavailable,
      note: 'describe_unavailable',
    );
  }

  /// Answers a question from text the app already has (a loaded document), with no
  /// image involved: same provider chain, same Arabic-only contract.
  Future<VisionDescription> answerFromText({
    required String context,
    required String question,
  }) async {
    final trimmed = context.trim();
    if (trimmed.isEmpty) {
      return const VisionDescription(source: VisionSource.unavailable, note: 'no_context');
    }
    // A 300-page document would blow the context window; the question is about
    // what is on screen, so the head of the text is the useful part.
    final clipped = trimmed.length > 6000 ? trimmed.substring(0, 6000) : trimmed;
    final prompt = '$documentPromptAr$clipped\n\nسؤال المستخدم: "$question"';

    final nvidiaOnly = _preference == VisionProviderPreference.nvidia;
    final groqOnly = _preference == VisionProviderPreference.groq;
    final offlineOnly = _preference == VisionProviderPreference.onDevice;

    if ((groqOnly || _preference == VisionProviderPreference.auto) && groqConfigured) {
      try {
        final text = await _describeWithGroq(
          Uint8List(0),
          arabic: true,
          promptOverride: prompt,
          textOnly: true,
          maxTokens: 700,
        );
        if (text != null && text.trim().isNotEmpty) {
          AppLogger.instance.log('vision', 'doc answer groq($_groqModel): ${text.trim()}');
          return VisionDescription(text: text.trim(), source: VisionSource.remote);
        }
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'doc answer groq failed: $e');
      }
      if (groqOnly) {
        return const VisionDescription(
          source: VisionSource.unavailable,
          note: 'doc_answer_unavailable',
        );
      }
    }

    if ((nvidiaOnly || _preference == VisionProviderPreference.auto) && remoteConfigured) {
      try {
        final text = await _describeRemotely(
          Uint8List(0),
          arabic: true,
          promptOverride: prompt,
          textOnly: true,
        );
        if (text != null && text.trim().isNotEmpty) {
          AppLogger.instance.log('vision', 'doc answer remote($_model): ${text.trim()}');
          return VisionDescription(text: text.trim(), source: VisionSource.remote);
        }
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'doc answer remote failed: $e');
      }
    }
    if (!nvidiaOnly && !groqOnly && !offlineOnly && !remoteConfigured && geminiConfigured) {
      try {
        final text = await _describeWithGemini(
          Uint8List(0),
          arabic: true,
          promptOverride: prompt,
          textOnly: true,
          maxTokens: 700,
        );
        if (text != null && text.trim().isNotEmpty) {
          AppLogger.instance.log('vision', 'doc answer gemini: ${text.trim()}');
          return VisionDescription(text: text.trim(), source: VisionSource.remote);
        }
      } on DioException catch (e) {
        _logDioFailure('doc', e);
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'doc answer gemini failed: $e');
      }
    }
    return const VisionDescription(
      source: VisionSource.unavailable,
      note: 'doc_answer_unavailable',
    );
  }

  /// The instruction for document questions. Explicitly allows "not in the text"
  /// — a model inventing an answer for a blind user is worse than one saying it
  /// could not find it.
  static const String documentPromptAr =
      'أنت مساعد بيقرا المستندات لشخص كفيف مصري. جاوب على سؤال المستخدم بالعامية المصرية '
      'البسيطة بس، في جملة لتلات جمل قصار، على أساس نص المستند اللي جاي. لو الجواب مش موجود '
      'في النص قول بصراحة إن المعلومة دي مش في المستند.\n\nنص المستند:\n';

  /// A plain text-in/text-out call on the same provider chain: Gemini first, then
  /// NVIDIA NIM. Used by the AI action router and document summarisation.
  ///
  /// Returns null when nothing usable came back — the caller decides whether to
  /// fall back to a deterministic path.
  Future<String?> completeText(String prompt, {int maxTokens = 400}) async {
    // On-device-only means no network calls at all, by the user's explicit choice.
    if (_preference == VisionProviderPreference.onDevice) return null;

    final nvidiaOnly = _preference == VisionProviderPreference.nvidia;
    final groqOnly = _preference == VisionProviderPreference.groq;
    // Groq first when configured: the AI *action router* calls this on every
    // utterance, and its round-trip sits between the user and any response —
    // the fastest text engine belongs there. Without a Groq key nothing here
    // changes: NVIDIA remains first, Gemini only when NVIDIA is absent.
    if ((groqOnly || _preference == VisionProviderPreference.auto) && groqConfigured) {
      try {
        final text = await _describeWithGroq(
          Uint8List(0),
          arabic: true,
          promptOverride: prompt,
          textOnly: true,
          maxTokens: maxTokens,
        );
        if (text != null && text.trim().isNotEmpty) return text.trim();
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'text groq failed: $e');
      }
      if (groqOnly) return null;
    }
    if (remoteConfigured && !groqOnly) {
      try {
        final text = await _describeRemotely(
          Uint8List(0),
          arabic: true,
          promptOverride: prompt,
          textOnly: true,
          // The NVIDIA VLM is a reasoning model: a small cap is spent thinking and
          // it answers with an empty string. `_describeRemotely` applies the floor.
          maxTokens: maxTokens,
        );
        if (text != null && text.trim().isNotEmpty) return text.trim();
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'text nvidia failed: $e');
      }
    }
    if (!nvidiaOnly && !groqOnly && !remoteConfigured && geminiConfigured) {
      try {
        final text = await _describeWithGemini(
          Uint8List(0),
          arabic: true,
          promptOverride: prompt,
          textOnly: true,
          maxTokens: maxTokens,
        );
        if (text != null && text.trim().isNotEmpty) return text.trim();
      } on DioException catch (e) {
        _logDioFailure('text', e);
      } on Object catch (e) {
        AppLogger.instance.log('vision', 'text gemini failed: $e');
      }
    }
    return null;
  }

  /// Summarises a document for a blind reader.
  Future<VisionDescription> summarizeText(String context) async {
    final trimmed = context.trim();
    if (trimmed.isEmpty) {
      return const VisionDescription(source: VisionSource.unavailable, note: 'no_context');
    }
    final clipped = trimmed.length > 6000 ? trimmed.substring(0, 6000) : trimmed;
    final summary = await completeText('$summarizePromptAr$clipped', maxTokens: 500);
    if (summary == null || summary.isEmpty) {
      return const VisionDescription(
        source: VisionSource.unavailable,
        note: 'summarize_unavailable',
      );
    }
    AppLogger.instance.log('vision', 'summary: $summary');
    return VisionDescription(text: summary, source: VisionSource.remote);
  }

  static const String summarizePromptAr =
      'لخّص النص اللي جاي ده لشخص كفيف، بالعامية المصرية البسيطة والواضحة بس، في تلات '
      'جمل مفيدة يقول فيها الملف ده عن إيه، وأهم الأرقام أو المواعيد أو الأسماء لو موجودة. '
      'اتكلم كإنك بتشرح لصاحبك، وما تضِفش أي معلومة مش موجودة في النص. '
      'مثال للأسلوب: "الملف ده عقد شغل، مدته سنة، وبيبدأ من أول الشهر الجاي."\n\nالنص:\n';

  /// Shrinks the frame before it leaves the device (see [compressFrameForUpload]).
  Future<Uint8List> _prepareFrame(Uint8List jpeg) async {
    try {
      final prepared = await compute(compressFrameForUpload, jpeg);
      if (prepared.isNotEmpty) {
        AppLogger.instance.log(
          'vision',
          'frame prepared: ${jpeg.length} → ${prepared.length} bytes',
        );
        return prepared;
      }
    } on Object catch (e) {
      AppLogger.instance.log('vision', 'frame compression skipped: $e');
    }
    return jpeg;
  }

  /// Splits a Walking Mode reply into its severity and the spoken sentence.
  ///
  /// The `[PROXIMITY: …]` tag is machine-readable state — it must never reach the
  /// voice, or the user hears "bracket proximity close" before every warning.
  /// Public + pure so the parsing is unit-tested without a model.
  @visibleForTesting
  static (ProximityLevel, String) parseProximity(String raw) {
    final pattern = RegExp(
      r'\[\s*PROXIMITY\s*:\s*(NONE|NEAR|CLOSE)\s*\]',
      caseSensitive: false,
    );
    final match = pattern.firstMatch(raw);
    final level = switch (match?.group(1)?.toUpperCase()) {
      'CLOSE' => ProximityLevel.close,
      'NEAR' => ProximityLevel.near,
      _ => ProximityLevel.none,
    };
    final spoken = raw.replaceAll(pattern, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return (level, spoken);
  }

  /// Google AI Studio `generateContent` with the frame inline as base64 JPEG.
  ///
  /// No `thinkingConfig`: on the newest flash models that parameter made the
  /// request fail outright (`INVALID_ARGUMENT`), and the lite models answer in a
  /// couple of seconds without it.
  Future<String?> _describeWithGemini(
    Uint8List jpeg, {
    required bool arabic,
    bool walking = false,
    String? promptOverride,

    /// Text-only request (document questions): no image part is sent.
    bool textOnly = false,
    /// Document pages need far more room than a one-sentence scene description;
    /// at the scene budget an OCR answer is truncated mid-line.
    int maxTokens = 320,
  }) async {
    final url =
        'https://generativelanguage.googleapis.com/v1beta/models/$_geminiModel:generateContent';
    final response = await _dio.post<Map<String, dynamic>>(
      url,
      options: Options(
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': _geminiKey,
        },
        receiveTimeout: const Duration(seconds: 45),
      ),
      data: {
        'contents': [
          {
            'parts': [
              // Always the Arabic instruction: this feature speaks Arabic to the
              // user, so the model must answer in Arabic regardless of the
              // device locale (that mismatch was a reported bug). Walking Mode
              // swaps in the mobility-safety instruction with proximity tags.
              {'text': promptOverride ?? (walking ? geminiWalkingPromptAr : geminiPromptAr)},
              if (!textOnly)
                {
                  'inline_data': {
                    'mime_type': 'image/jpeg',
                    'data': base64Encode(jpeg),
                  },
                },
            ],
          },
        ],
        'generationConfig': {'temperature': 0.2, 'maxOutputTokens': maxTokens},
      },
    );
    final candidates = response.data?['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final content = candidates.first is Map ? (candidates.first as Map)['content'] : null;
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List) return null;
    final buffer = StringBuffer();
    for (final part in parts) {
      if (part is Map && part['text'] is String) {
        buffer.write(part['text'] as String);
      }
    }
    final text = buffer.toString().trim();
    return text.isEmpty ? null : text;
  }

  /// Groq (OpenAI-compatible) vision/text call with Llama 4 Scout.
  ///
  /// Unlike the NVIDIA reasoning model there is no thinking budget to feed:
  /// Scout answers directly, so [maxTokens] is spent on the answer itself and
  /// a tight scene cap keeps latency (and the user's wait) down. The payload
  /// shape mirrors [_describeRemotely] so the two engines stay interchangeable.
  Future<String?> _describeWithGroq(
    Uint8List jpeg, {
    required bool arabic,
    bool walking = false,
    String? promptOverride,
    bool textOnly = false,
    int maxTokens = 320,
  }) async {
    final prompt =
        promptOverride ?? (walking ? geminiWalkingPromptAr : geminiPromptAr);
    final dataUrl = 'data:image/jpeg;base64,${base64Encode(jpeg)}';
    final response = await _dio.post<Map<String, dynamic>>(
      '$groqBaseUrl/chat/completions',
      options: Options(headers: {
        'Authorization': 'Bearer $_groqKey',
        'Content-Type': 'application/json',
      }),
      data: {
        'model': _groqModel,
        'max_tokens': maxTokens,
        'temperature': 0.2,
        'messages': [
          {
            'role': 'user',
            'content': textOnly
                ? prompt
                : [
                    {'type': 'text', 'text': prompt},
                    {
                      'type': 'image_url',
                      'image_url': {'url': dataUrl},
                    },
                  ],
          },
        ],
      },
    );
    final choices = response.data?['choices'];
    if (choices is List && choices.isNotEmpty) {
      final message = choices.first is Map ? (choices.first as Map)['message'] : null;
      final content = message is Map ? message['content'] : null;
      if (content is String && content.trim().isNotEmpty) return content;
    }
    return null;
  }

  Future<String?> _describeRemotely(
    Uint8List jpeg, {
    required bool arabic,
    String? promptOverride,

    /// Text-only request: a plain string message instead of image content parts.
    bool textOnly = false,

    /// Reasoning VLMs (nemotron) spend most of the budget thinking before they
    /// answer, so a small cap returns an empty `content`. Measured on a real
    /// frame with `nvidia/nemotron-3.5-super-vl-120b-a12b`: ~350 reasoning tokens
    /// for a one-line answer and ~1300 for a scene read, so anything under ~1500
    /// is a coin flip. The floor below is applied to the cap, not replacing it.
    int maxTokens = 2200,
  }) async {
    // Measured: ~350 reasoning tokens for a one-line answer and ~1300 for a
    // full scene read, so 1500 is the point where a short prompt reliably gets
    // through. Lower than before (1800) because the tightened scene prompt asks
    // for less, and every token of headroom is latency the user waits through.
    const reasoningFloor = 1500;
    final budget = maxTokens < reasoningFloor ? reasoningFloor : maxTokens;
    final base = _baseUrl.isEmpty ? 'https://integrate.api.nvidia.com/v1' : _baseUrl;
    final dataUrl = 'data:image/jpeg;base64,${base64Encode(jpeg)}';
    final response = await _dio.post<Map<String, dynamic>>(
      '$base/chat/completions',
      options: Options(headers: {
        'Authorization': 'Bearer $_apiKey',
        'Content-Type': 'application/json',
      }),
      data: {
        'model': _model,
        'max_tokens': budget,
        'temperature': 0.2,
        'messages': [
          {
            'role': 'user',
            'content': textOnly
                ? (promptOverride ?? _systemPrompt)
                : [
                    {'type': 'text', 'text': promptOverride ?? _systemPrompt},
                    {
                      'type': 'image_url',
                      'image_url': {'url': dataUrl},
                    },
                  ],
          },
        ],
      },
    );
    final choices = response.data?['choices'];
    if (choices is List && choices.isNotEmpty) {
      final message = choices.first is Map ? (choices.first as Map)['message'] : null;
      final content = message is Map ? message['content'] : null;
      if (content is String && content.trim().isNotEmpty) return content;
      // A reasoning model that spent its whole budget thinking returns an empty
      // `content` next to a full `reasoning_content`. Report that rather than
      // logging a blank success, or an empty answer looks like a broken screen.
      final reasoning = message is Map ? message['reasoning_content'] : null;
      if (reasoning is String && reasoning.trim().isNotEmpty) {
        AppLogger.instance.log(
          'vision',
          'remote($_model): entire token budget spent on reasoning, no answer returned',
        );
      }
      return null;
    }
    return null;
  }

  /// Fast on-device-only description (ML Kit labels → one spoken sentence).
  ///
  /// Used by Live Assist as the *interim* line while the cloud model is still
  /// thinking: the user hears "فيه كرسي وترابيزة قدامك" within a fraction of a
  /// second instead of waiting in silence for the rich description. Never
  /// throws — an unavailable detector returns [VisionSource.unavailable].
  Future<VisionDescription> describeOnDeviceFast(
    Uint8List jpeg, {
    required bool arabic,
  }) async {
    if (jpeg.isEmpty) {
      return const VisionDescription(
        source: VisionSource.unavailable,
        note: 'empty_frame',
      );
    }
    final frame = await _prepareFrame(jpeg);
    // Tier 1: on-device object detection with boxes — direction and rough
    // distance included, answered in well under a second.
    final objects = await _detectObjectsInFrame(frame);
    final objectText = composeObjectSentence(objects, arabic: arabic);
    if (objectText != null) {
      var closest = ProximityLevel.none;
      for (final object in objects) {
        if (object.proximity == ProximityLevel.close) {
          closest = ProximityLevel.close;
          break;
        }
        if (object.proximity == ProximityLevel.near) {
          closest = ProximityLevel.near;
        }
      }
      return VisionDescription(
        text: objectText,
        source: VisionSource.onDevice,
        labels: objects.map((o) => o.label).toList(),
        proximity: closest,
      );
    }
    // Tier 2: the label-only detector, exactly as before.
    return _describeOnDevice(frame, arabic: arabic);
  }

  /// Runs the native on-device detector over [jpeg] and returns boxes at or
  /// above [objectConfidence], most confident first. Empty on any failure
  /// (no plugin on this host, detector unavailable): callers fall through to
  /// the label path rather than knowing the difference.
  Future<List<DetectedObject>> detectObjects(Uint8List jpeg) async {
    if (jpeg.isEmpty) return const [];
    final frame = await _prepareFrame(jpeg);
    return _detectObjectsInFrame(frame);
  }

  Future<List<DetectedObject>> _detectObjectsInFrame(Uint8List frame) async {
    File? temp;
    try {
      final dir = await getTemporaryDirectory();
      temp = File('${dir.path}/detect_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await temp.writeAsBytes(frame, flush: true);
      final raw = await _objectChannel.invokeMethod<List<dynamic>>(
        'detect',
        {'path': temp.path},
      );
      if (raw == null) return const [];
      final detected = raw
          .whereType<Map<dynamic, dynamic>>()
          .map(DetectedObject.fromMap)
          .where((o) => o.label.isNotEmpty && o.confidence >= objectConfidence)
          .toList()
        ..sort((a, b) => b.confidence.compareTo(a.confidence));
      AppLogger.instance.log(
        'vision',
        'on-device objects=${detected.map((o) => '${o.label}(${o.confidence.toStringAsFixed(2)})').join(', ')}',
      );
      return detected;
    } on Object catch (e) {
      AppLogger.instance.log('vision', 'object detection unavailable: $e');
      return const [];
    } finally {
      try {
        if (temp != null && temp.existsSync()) temp.deleteSync();
      } on Object catch (_) {}
    }
  }

  /// Spoken Egyptian sentence from detected boxes, nearest/most confident
  /// first, capped at three objects so the interim line stays one breath.
  /// Pure (unit-tested without a detector): takes already-filtered objects.
  static String? composeObjectSentence(
    List<DetectedObject> objects, {
    required bool arabic,
  }) {
    if (objects.isEmpty) return null;
    final seen = <String>{};
    final phrases = <String>[];
    for (final object in objects) {
      if (!seen.add(object.label.toLowerCase())) continue;
      phrases.add(
        arabic
            ? '${object.labelAr} ${object.directionAr} ${object.proximityAr}'
            : '${object.label} ${object.directionEn}, '
                '${object.proximity == ProximityLevel.close ? 'very close' : object.proximity == ProximityLevel.near ? 'a few steps away' : 'far away'}',
      );
      if (phrases.length >= 3) break;
    }
    if (phrases.isEmpty) return null;
    return arabic
        ? 'فيه ${phrases.join('، وفيه ')}.'
        : 'I can see ${phrases.join(', and ')}.';
  }

  Future<VisionDescription> _describeOnDevice(
    Uint8List jpeg, {
    required bool arabic,
  }) async {
    final labeler = await _ensureLabeler();
    if (labeler == null) {
      return const VisionDescription(
        source: VisionSource.unavailable,
        note: 'on_device_detector_unavailable',
      );
    }
    File? temp;
    try {
      final dir = await getTemporaryDirectory();
      temp = File('${dir.path}/vision_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await temp.writeAsBytes(jpeg, flush: true);
      final labels = await labeler.processImage(InputImage.fromFilePath(temp.path));
      final names = labels
          .where((label) => label.confidence >= 0.55)
          .map((label) => label.label)
          .toList();
      AppLogger.instance.log(
        'vision',
        'on-device labels=${names.take(6).join(', ')}'
            '${names.isEmpty ? ' (none above threshold)' : ''}',
      );
      final text = composeSentence(names, arabic: arabic);
      return VisionDescription(
        text: text,
        source: text == null ? VisionSource.unavailable : VisionSource.onDevice,
        labels: names,
        note: text == null ? 'nothing_recognised' : null,
      );
    } on Object catch (e) {
      AppLogger.instance.log('vision', 'on-device analysis failed: $e');
      return VisionDescription(
        source: VisionSource.unavailable,
        note: '$e',
      );
    } finally {
      try {
        if (temp != null && temp.existsSync()) temp.deleteSync();
      } on Object catch (_) {}
    }
  }

  Future<ImageLabeler?> _ensureLabeler() async {
    if (_labelerUnavailable) return null;
    if (_labeler != null) return _labeler;
    try {
      _labeler = ImageLabeler(
        options: ImageLabelerOptions(confidenceThreshold: 0.55),
      );
      return _labeler;
    } on Object catch (e) {
      _labelerUnavailable = true;
      AppLogger.instance.log('vision', 'image labeler unavailable: $e');
      return null;
    }
  }

  Future<void> dispose() async {
    try {
      await _labeler?.close();
    } on Object catch (_) {}
    _labeler = null;
  }

  /// Builds the spoken sentence from detector labels, or null when nothing
  /// recognisable was found (the caller then shows a status instead of talking).
  ///
  /// Public and pure so the label→Arabic mapping can be unit-tested without a
  /// device: this is the part that decides whether an Arabic user hears an
  /// Arabic sentence or silence.
  @visibleForTesting
  static String? composeSentence(List<String> labels, {required bool arabic}) {
    final mapped = <String>[];
    String? hazard;
    var person = false;
    for (final label in labels) {
      final key = label.toLowerCase();
      if (_hazards.contains(key)) {
        hazard ??= arabic ? _arLabels[key] : key;
        continue;
      }
      if (key == 'person' || key == 'people' || key == 'face' || key == 'human') {
        person = true;
        continue;
      }
      final translated = arabic ? _arLabels[key] : key;
      if (translated != null && !mapped.contains(translated)) mapped.add(translated);
      if (mapped.length >= 3) break;
    }
    if (hazard == null && !person && mapped.isEmpty) return null;

    final buffer = StringBuffer();
    if (arabic) {
      if (person) {
        buffer.write('يظهر شخص أمامك. ');
      }
      if (hazard != null) {
        buffer.write('احترس، $hazard في الطريق. ');
      }
      if (mapped.isNotEmpty) {
        buffer.write('أرى أمامك: ${mapped.join('، ')}.');
      } else if (hazard == null && !person) {
        return null;
      }
    } else {
      if (person) buffer.write('There is a person in front of you. ');
      if (hazard != null) buffer.write('Careful, $hazard ahead. ');
      if (mapped.isNotEmpty) buffer.write('I can see: ${mapped.join(', ')}.');
    }
    final text = buffer.toString().trim();
    return text.isEmpty ? null : text;
  }

  /// Labels that deserve a warning rather than a plain mention.
  static const Set<String> _hazards = {
    'car', 'vehicle', 'automobile', 'truck', 'motorcycle', 'bicycle', 'stairs',
    'knife', 'fire', 'flame', 'smoke', 'hole', 'water', 'glass', 'ladder',
    'traffic light', 'road', 'street', 'bottle', 'hot dog', 'coffee',
  };

  /// The bit of ML Kit's ~400 English labels that a room / street scene actually
  /// produces, mapped to Arabic. Unmapped labels are skipped rather than spoken
  /// as English words inside an Arabic sentence.
  static const Map<String, String> _arLabels = {
    'chair': 'كرسي', 'table': 'طاولة', 'desk': 'مكتب', 'door': 'باب',
    'window': 'نافذة', 'wall': 'جدار', 'floor': 'أرضية', 'ceiling': 'سقف',
    'furniture': 'أثاث', 'couch': 'أريكة', 'sofa': 'أريكة', 'bed': 'سرير',
    'shelf': 'رف', 'bookcase': 'خزانة كتب', 'cabinet': 'خزانة', 'drawer': 'درج',
    'lamp': 'مصباح', 'light': 'إضاءة', 'mirror': 'مرآة', 'carpet': 'سجادة',
    'rug': 'سجادة', 'pillow': 'وسادة', 'curtain': 'ستارة', 'plant': 'نبات',
    'flower': 'زهرة', 'tree': 'شجرة', 'bottle': 'قارورة', 'cup': 'كوب',
    'mug': 'كوب', 'glass': 'كأس', 'plate': 'طبق', 'bowl': 'وعاء',
    'food': 'طعام', 'fruit': 'فاكهة', 'book': 'كتاب', 'paper': 'ورق',
    'laptop': 'حاسوب محمول', 'computer': 'حاسوب', 'monitor': 'شاشة', 'screen': 'شاشة',
    'keyboard': 'لوحة مفاتيح', 'mouse': 'فأرة', 'phone': 'هاتف', 'mobile phone': 'هاتف',
    'television': 'تلفاز', 'tv': 'تلفاز', 'bag': 'حقيبة', 'backpack': 'حقيبة ظهر',
    'handbag': 'حقيبة يد', 'shoe': 'حذاء', 'clothing': 'ملابس', 'shirt': 'قميص',
    'trousers': 'بنطال', 'hat': 'قبعة', 'glasses': 'نظارة', 'watch': 'ساعة',
    'clock': 'ساعة', 'toy': 'لعبة', 'ball': 'كرة', 'box': 'صندوق',
    'basket': 'سلة', 'bin': 'سلة مهملات', 'refrigerator': 'ثلاجة', 'oven': 'فرن',
    'stove': 'موقد', 'sink': 'حوض', 'microwave': 'ميكروويف', 'kitchen': 'مطبخ',
    'bathroom': 'حمام', 'toilet': 'مرحاض', 'towel': 'منشفة', 'staircase': 'سلالم',
    'stairs': 'سلالم', 'lift': 'مصعد', 'car': 'سيارة', 'vehicle': 'مركبة',
    'bicycle': 'دراجة', 'motorcycle': 'دراجة نارية', 'bus': 'حافلة', 'truck': 'شاحنة',
    'road': 'طريق', 'street': 'شارع', 'sidewalk': 'رصيف', 'building': 'مبنى',
    'sign': 'لافتة', 'signboard': 'لافتة', 'traffic light': 'إشارة مرور',
    'knife': 'سكين', 'spoon': 'ملعقة', 'fork': 'شوكة', 'pan': 'مقلاة',
    'tray': 'صينية', 'cardboard': 'كرتون', 'wood': 'خشب', 'metal': 'معدن',
    'pillowcase': 'وسادة', 'keyboard shortcut': 'لوحة مفاتيح', 'pet': 'حيوان أليف',
    'dog': 'كلب', 'cat': 'قطة', 'bird': 'طائر', 'water': 'ماء',
    'ladder': 'سُلَّم', 'fire': 'حريق', 'smoke': 'دخان', 'hole': 'حفرة',
  };
}
