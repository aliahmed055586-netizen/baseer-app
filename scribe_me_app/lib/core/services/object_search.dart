import 'voice_intent.dart';

/// Thirds of the *image*, not positions relative to the user's body.
enum ImageRegion { left, center, right, unknown }

class ObjectSearch {
  ObjectSearch(this.target);
  final String target;
  static const limit = Duration(seconds: 20);
  static const maxFrames = 8;
  static const frameLimit = Duration(seconds: 4);
  int frames = 0;
  ImageRegion? _previous;
  int _previousMs = 0;

  static final _request = RegExp(
    r'^(?:(?:لو سمحت|من فضلك|ممكن|please) )?(?:فين|اين|دور(?:لي| لي)? (?:علي|ع)|(?:ابحث|تبحث)(?: لي)? عن|لاقيلي|find(?: me)?|where is|look for) (.+)$',
  );
  static final _cancel = RegExp(
    r'^(?:الغي البحث|الغي التدوير|الغ البحث|cancel search)$',
  );
  static bool cancelRequested(String transcript) =>
      _cancel.hasMatch(VoiceIntentParser.withoutWake(transcript));

  static String? requestedTarget(String transcript) {
    if (VoiceIntentParser.isUrgentStop(transcript)) return null;
    final command = VoiceIntentParser.withoutWake(
      transcript,
    ).replaceFirst(RegExp(r' (?:لو سمحت|من فضلك|please)$'), '');
    final name = _request.firstMatch(command)?.group(1);
    if (name == null || !validTarget(name)) return null;
    if (RegExp(
      r'^(?:انا|انت|احنا|مكاني|اقرب|مكان|الاعدادات|صفحه|زر|الوقت|my location|settings|the nearest)(?: |$)',
    ).hasMatch(name))
      return null;
    return name;
  }

  static bool validTarget(String name) =>
      name.length >= 2 &&
      name.length <= 48 &&
      RegExp(
        r'^[\p{L}\p{N}]+(?: [\p{L}\p{N}]+){0,4}$',
        unicode: true,
      ).hasMatch(name);

  /// Never read arbitrary model output. Missing, ambiguous and invalid results
  /// cannot confirm a candidate; an unavailable provider is handled separately.
  static ImageRegion? parse(String? response) =>
      switch (response?.trim().toUpperCase()) {
        'LEFT' => ImageRegion.left,
        'CENTER' => ImageRegion.center,
        'RIGHT' => ImageRegion.right,
        'UNKNOWN' => ImageRegion.unknown,
        _ => null,
      };

  void resetCandidate() => _previous = null;

  ImageRegion? observe(ImageRegion region, int captureMs) {
    if (region == ImageRegion.unknown) {
      resetCandidate();
      return null;
    }
    final gap = captureMs - _previousMs;
    final confirmed = _previous == region && gap >= 500 && gap <= 5000;
    _previous = region;
    _previousMs = captureMs;
    return confirmed ? region : null;
  }

  static String location(ImageRegion region, bool arabic) => switch (region) {
    ImageRegion.left =>
      arabic
          ? 'غالبًا على شمال الصورة.'
          : 'Likely on the left of the image.',
    ImageRegion.center =>
      arabic
          ? 'غالبًا في نص الصورة.'
          : 'Likely in the center of the image.',
    ImageRegion.right =>
      arabic
          ? 'غالبًا على يمين الصورة.'
          : 'Likely on the right of the image.',
    ImageRegion.unknown =>
      arabic
          ? 'مش قادر أحدد المكان في الصورة.'
          : 'I could not locate it in the image.',
  };
}
