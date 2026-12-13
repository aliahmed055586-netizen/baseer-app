/// Audio IDs are stable: each row was recorded once, then combined offline
/// with three direction recordings. Never infer a direction from a label.
class SceneClips {
  SceneClips._();
  static const objects = [
    'كرسي', 'ترابيزة', 'كنبة', 'مكتب', 'سرير', 'دولاب',
    'باب', 'حيطة', 'عمود', 'سلم', 'رصيف', 'حفرة',
    'شخص', 'عربية', 'موتوسيكل', 'عجلة', 'أتوبيس', 'شجرة',
    'موبايل', 'لابتوب', 'كتاب', 'شنطة', 'كوباية', 'إزازة',
    'شباك', 'شاشة', 'تليفزيون', 'قطة', 'كلب', 'صندوق',
  ];
  static const _directions = {
    'ahead': ['قدامك', 'قصادك', 'أمامك'],
    'right': ['على يمينك', 'يمينك', 'على اليمين', 'يمين'],
    'left': ['على شمالك', 'شمالك', 'على الشمال', 'على يسارك', 'يسارك', 'شمال', 'يسار'],
  };
  static const messages = {
    'مش قادر أحدد أمان الطريق.': 'unknown',
    'فيه جسم في نُصّ الصورة. المسافة مش معروفة.': 'center',
    'الكاميرا شغّالة.': 'started',
    'وقفت وضع المشي': 'walkoff',
    'الوصف شغّال.': 'running',
    'خلصت الجلسة.': 'ended',
    'الصورة مش واضحة.': 'unclear',
    'مش شايف دلوقتي. اتأكد من الكاميرا.': 'camera',
    'الاتصال بطيء. مفيش تنبيه حديث.': 'slow',
    'تنبيهات المشي مش متاحة.': 'offline',
  };
  static String _key(String text) => text.trim()
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
      .replaceAll(RegExp('[أإآ]'), 'ا').replaceAll('ة', 'ه')
      .replaceAll(RegExp(r'\s+'), ' ').replaceFirst(RegExp(r'\.$'), '');

  static final _index = <String,String>{
    for (final entry in messages.entries) _key(entry.key): entry.value,
    for (final (id, noun) in objects.indexed) ...{
      for (final phrase in [noun, 'فيه $noun', 'ظاهر في الصورة: $noun'])
        _key(phrase): '$id',
      for (final direction in _directions.entries)
        for (final side in direction.value)
          for (final phrase in ['$side $noun', '$noun $side', 'فيه $noun $side', '$side فيه $noun'])
            _key(phrase): '${direction.key}_$id',
    },
  };

  // Whole sentences only. Do not strip negations, uncertainty, question marks,
  // additional hazards or qualifiers like "سلم نازل" to force an audio hit.
  static String? asset(String text) {
    final id = _index[_key(text)];
    return id == null ? null : 'assets/audio/scene_$id.mp3';
  }
}
