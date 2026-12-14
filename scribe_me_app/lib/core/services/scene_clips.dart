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
    'تلاجة', 'بوتاجاز', 'حوض', 'غسالة', 'مروحة', 'تكييف', 'سخان', 'ميكروويف', 'فرن',
    'طبق', 'معلقة', 'شوكة', 'حلة', 'صينية', 'براد', 'علبة', 'كيس', 'فنجان',
    'قلم', 'ورقة', 'كشكول', 'مسطرة', 'نضارة', 'ساعة', 'محفظة', 'مفتاح', 'ريموت',
    'تابلت', 'كمبيوتر', 'سماعة', 'شاحن', 'كابل', 'ماوس', 'كيبورد', 'طابعة', 'كاميرا',
    'سجادة', 'ستارة', 'مخدة', 'بطانية', 'مراية', 'رف', 'لمبة', 'نجفة', 'لوحة',
    'شارع', 'محل', 'مبنى', 'سور', 'بوابة', 'لافتة', 'إشارة مرور', 'كوبري', 'ميدان',
    'تاكسي', 'ميكروباص', 'توك توك', 'شاحنة', 'قطار', 'مترو', 'محطة', 'موقف', 'عربية أطفال',
    'سور حديد', 'حجر', 'حاجز', 'مطب', 'سلمة', 'سلم نازل', 'سلم طالع', 'باب مفتوح', 'باب مقفول',
    'تيشيرت', 'قميص', 'بنطلون', 'جاكيت', 'فستان', 'طرحة', 'كوتشي', 'جزمة', 'شبشب',
    'أسانسير', 'مدخل', 'مخرج', 'ممر', 'مقبض', 'درج', 'سبورة', 'كرسي متحرك', 'سلة مهملات',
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
      .replaceAll('،', ' ').replaceAll(',', ' ')
      .replaceAll(RegExp(r'\s+'), ' ').replaceFirst(RegExp(r'[.!]$'), '').trim();

  static final _direct = <String,String>{
    for (final entry in messages.entries) _key(entry.key): entry.value,
    for (final (id, noun) in objects.indexed) _key(noun): '$id',
  };
  static final _sides = {
    for (final entry in _directions.entries)
      for (final side in entry.value) _key(side): entry.key,
  };

  // Whole sentences only. Preserve negative statements, questions, qualifiers
  // and multiple hazards instead of matching just one word inside a sentence.
  static String? asset(String text) {
    final key = _key(text);
    final exact = _direct[key];
    if (exact != null) return 'assets/audio/scene_$exact.mp3';
    final phrase = key.replaceFirst(RegExp(r'^(?:فيه |في |ظاهر في الصوره: )'), '')
        .replaceFirst(RegExp(r'^علي '), 'على ').replaceAll(' علي يمينك', ' على يمينك').replaceAll(' علي شمالك', ' على شمالك');
    for (final side in _sides.entries) {
      final label = side.key;
      String? noun;
      if (phrase.startsWith('$label ')) {
        noun = phrase.substring(label.length + 1).replaceFirst(RegExp(r'^فيه? '), '');
      } else if (phrase.endsWith(' $label')) {
        noun = phrase.substring(0, phrase.length - label.length - 1);
      }
      final id = _direct[noun];
      if (id != null && int.tryParse(id) != null) {
        return 'assets/audio/scene_${side.value}_$id.mp3';
      }
    }
    final id = _direct[phrase];
    return id != null && int.tryParse(id) != null ? 'assets/audio/scene_$id.mp3' : null;
  }
}
