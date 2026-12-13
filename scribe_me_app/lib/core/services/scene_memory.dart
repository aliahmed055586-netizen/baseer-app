/// A rolling comparison of automatic descriptions, not an object tracker.
/// Only the latest normalized observation is kept. Never infer movement,
/// disappearance, or safety from something the next model omitted.
class SceneMemory {
  static const _gapMs = 10000;
  static const _reminderMs = 6000;
  String? _scope;
  List<String> _keys = const [];
  int _seen = 0, _announced = 0;
  SceneUpdate? _pending;

  void clear() {
    _scope = null;
    _keys = const [];
    _pending = null;
  }

  /// [nowMs] is monotonic. [scope] includes camera, language, mode, source
  /// and alert level: a severity change must never look like a repeat.
  SceneUpdate? observe(
    String description, {
    required int nowMs,
    required String scope,
    required bool urgent,
    required bool walking,
  }) {
    final text = description.trim();
    if (text.isEmpty) return null;
    final protected =
        urgent || walking || _sensitive.hasMatch(_normalize(text));
    final sentences = protected ? [text] : text.split(_boundary);
    // A phrase with a pronoun, or two linked sentences, depends on order.
    // Treat the whole utterance as one unit unless both clauses stand alone.
    final independent =
        sentences.length == 2 &&
        sentences.every((s) => _independent.hasMatch(_normalize(s)));
    final parts = independent ? sentences : [text];
    final keys = parts.map((s) => _key(s, strict: protected)).toList();
    final context = '$scope/$urgent/$walking/$protected';
    final continuous =
        context == _scope && nowMs >= _seen && nowMs - _seen < _gapMs;
    _seen = nowMs;
    var line = text;
    if (continuous) {
      // Keep multiplicity: two identical clauses aren't necessarily one object.
      final remaining = [..._keys];
      final added = <String>[];
      for (var i = 0; i < keys.length; i++) {
        if (!remaining.remove(keys[i])) added.add(parts[i]);
      }
      final same = remaining.isEmpty && added.isEmpty;
      if (same && (!urgent || nowMs - _announced < _reminderMs)) return null;
      // Only shorten a self-contained sentence when its context was spoken.
      // Never splice words, strip negation or invent a transition.
      if (independent && _pending == null && added.length == 1) {
        line = added.single;
      }
    }
    _scope = context;
    _keys = keys;
    _announced = nowMs;
    final update = SceneUpdate(line);
    _pending = update;
    return update;
  }

  /// A failed or superseded utterance isn't evidence the user heard the scene.
  void complete(SceneUpdate update, bool spoken) {
    if (!identical(update, _pending)) return;
    if (!spoken) clear();
    _pending = null;
  }

  static final _boundary = RegExp(r'(?<=[.!])\s+');
  static final _spaces = RegExp(r'\s+');
  static final _alef = RegExp('[إأآ]');
  static final _marks = RegExp(r'[ـ\u064B-\u0652\u0670]');
  static final _ending = RegExp(r'[.!]+$');
  static final _intro = RegExp(
    r'^(?:انا شايف|شايف|ظاهر في الصورة|في الصورة|i can see)[:،, ]+',
  );
  static final _exists = RegExp(r'^(?:فيه|يوجد|هناك|there is) ');
  static final _ahead = RegExp(r'^(?:امامك|قدامك|قصادك)[:،, ]+(?:فيه )?');
  static final _independent = RegExp(
    r'^(?:فيه|يوجد|هناك|قدامك|امامك|قصادك|على يمينك|على شمالك|there is|there are) ',
  );
  static final _sensitive = RegExp(
    r'احترس|خلي بالك|انتبه|خطر|تحذير|عائق|عقبة|سلم|درج|حفرة|نار|بيتحرك|بيقرب|'
    r'مش |مفيش|مافيش|ممكن|يمكن|غير واضح|مكتوب|لافتة|علامة|نص |[0-9٠-٩؟?]|'
    r'جنبه|وراه|قدامه|عليه|تحته|فوقه|منه|فيها|بجانبه|ده |دي |'
    r'\b(?:not|no|maybe|might|unclear|sign|text|it|its|that|this|behind|moving|danger|careful|warning|stairs|obstacle)\b',
  );

  static String _normalize(String s) => s
      .toLowerCase()
      .replaceAll(_marks, '')
      .replaceAll(_alef, 'ا')
      .replaceAll(_spaces, ' ')
      .trim();

  static String _key(String s, {required bool strict}) {
    final normalized = _normalize(s).replaceFirst(_ending, '');
    if (strict) return normalized;
    return normalized
        .replaceFirst(_intro, '')
        .replaceFirst(_exists, '')
        .replaceFirst(_ahead, 'قدامك ')
        .replaceAll('على يمينك', 'يمينك')
        .replaceAll('على شمالك', 'شمالك');
  }
}

class SceneUpdate {
  const SceneUpdate(this.line);
  final String line;
}
