import '../services/voice_intent.dart';
import 'voice_action.dart';

/// Deterministic (offline) Egyptian-Arabic phone-control commands.
///
/// The AI router can phrase these too, but the everyday ones — "افتح واتساب",
/// "دوس على إرسال", "شغّل الكشاف" — must work instantly and with no network,
/// exactly like the in-app navigation phrases. Anything this parser does not
/// recognise returns null and the normal routing (camera / document / AI)
/// takes over untouched.
///
/// Matching runs on [VoiceIntentParser.normalize] output so recogniser
/// spelling variants (أ/ا, ة/ه, ى/ي, shadda) fold once, here. Payloads that
/// must reach the phone verbatim (typed text, app names) are taken from the
/// *original* transcript by token position, never from the normalised text.
class DeviceVoiceParser {
  DeviceVoiceParser._();

  /// In-app destinations that must never be mistaken for another app:
  /// "افتح الكاميرا" is Baseer's scanner, not the stock camera app.
  static const Set<String> _inAppDestinations = {
    'الكاميرا',
    'الكاميرا المباشره',
    'المساعد المباشر',
    'الاعدادات',
    'الملفات',
    'السجل',
    'حسابي',
    'الرئيسيه',
    'الهوم',
    'المستند',
    'الصوره',
    'الكاميرا الاماميه',
  };

  /// Parses [transcript] into a phone-control [VoiceAction], or null when it
  /// is not one. Order matters: specific settings and the notifications panel
  /// are checked before the generic "open X" pattern, so "شغل الكشاف" turns
  /// the torch on instead of trying to launch an app called الكشاف.
  static VoiceAction? parse(String transcript) {
    final text = VoiceIntentParser.normalize(transcript);
    if (text.isEmpty) return null;
    final tokens = text.split(' ');
    final original = transcript.trim().split(RegExp(r'\s+'));

    var action = _notificationsPanel(text);
    if (action != null) return action;
    action = _readNotifications(text);
    if (action != null) return action;
    action = _readScreen(text);
    if (action != null) return action;
    action = _typeText(tokens, original);
    if (action != null) return action;
    action = _clickElement(text);
    if (action != null) return action;
    action = _deviceSetting(text);
    if (action != null) return action;
    action = _globalAction(text, tokens);
    if (action != null) return action;
    return _openApp(tokens, original, text);
  }

  static VoiceAction? _notificationsPanel(String text) {
    const phrases = [
      'افتح الاشعارات', 'نزل الاشعارات', 'اسحب الاشعارات', 'افتح شريط الاشعارات',
      'show notifications', 'open notifications',
    ];
    for (final phrase in phrases) {
      if (text.contains(VoiceIntentParser.normalize(phrase))) {
        return const VoiceAction(
          type: VoiceActionType.deviceGlobal,
          control: 'notifications',
          reason: 'device_parser',
        );
      }
    }
    return null;
  }

  static VoiceAction? _readNotifications(String text) {
    const phrases = [
      'اقرأ الاشعارات', 'اقرأ اشعاراتي', 'ايه الاشعارات', 'إيه الإشعارات',
      'عندك اشعارات ايه', 'فيه اشعارات', 'اقرالي الاشعارات', 'read my notifications',
      'read notifications',
    ];
    for (final phrase in phrases) {
      if (text.contains(VoiceIntentParser.normalize(phrase))) {
        return const VoiceAction(
          type: VoiceActionType.readNotifications,
          reason: 'device_parser',
        );
      }
    }
    // "إشعاراتي" alone is almost always asking to hear them.
    if (text == 'اشعاراتي' || text == 'الاشعارات') {
      return const VoiceAction(
        type: VoiceActionType.readNotifications,
        reason: 'device_parser',
      );
    }
    return null;
  }

  static VoiceAction? _readScreen(String text) {
    const phrases = [
      'ايه اللي علي الشاشه', 'إيه اللي على الشاشة', 'اقرأ الشاشه', 'اقرا الشاشه',
      'صفلي الشاشه', 'وصف الشاشه', 'اللي علي الشاشه دلوقتي',
      'إيه اللي على الشاشة دلوقتي', 'what is on screen', 'read the screen',
      'describe the screen',
    ];
    for (final phrase in phrases) {
      if (text.contains(VoiceIntentParser.normalize(phrase))) {
        return const VoiceAction(
          type: VoiceActionType.readScreen,
          reason: 'device_parser',
        );
      }
    }
    return null;
  }

  static VoiceAction? _typeText(List<String> tokens, List<String> original) {
    // "اكتب <text>" / "اكتبلي <text>" / "اكتب لي <text>" / "type <text>".
    // The payload comes from the original tokens so the user's punctuation
    // and dialect spelling survive; only the command word is normalised away.
    int skip = 0;
    if (tokens.isNotEmpty &&
        (tokens.first == 'اكتب' || tokens.first == 'اكتبلي' || tokens.first == 'type')) {
      skip = 1;
      if (tokens.first == 'اكتب' && tokens.length > 1 && tokens[1] == 'لي') {
        skip = 2;
      }
    }
    if (skip == 0 || original.length <= skip) return null;
    final typed = original.sublist(skip).join(' ').trim();
    if (typed.isEmpty) return null;
    return VoiceAction(
      type: VoiceActionType.typeText,
      textToType: typed,
      reason: 'device_parser',
    );
  }

  static VoiceAction? _clickElement(String text) {
    const prefixes = [
      'دوس علي', 'دوس على', 'اضغط علي', 'اضغط على', 'انقر علي', 'انقر على',
      'دوس', 'tap', 'click', 'press',
    ];
    for (final prefix in prefixes) {
      final needle = VoiceIntentParser.normalize(prefix);
      if (text == needle) return null; // a bare "دوس" has nothing to tap
      if (text.startsWith('$needle ')) {
        var target = text.substring(needle.length).trim();
        // "دوس على زر الإرسال" — the node is labelled إرسال, not زر الإرسال.
        if (target.startsWith('زر ')) target = target.substring(2).trim();
        if (target.isEmpty) return null;
        return VoiceAction(
          type: VoiceActionType.clickElement,
          target: target,
          reason: 'device_parser',
        );
      }
    }
    return null;
  }

  static bool _turningOff(String text) =>
      text.contains('طفي') ||
      text.contains('اطفي') ||
      text.contains('اقفل') ||
      text.contains('اوقف') ||
      text.contains('turn off') ||
      text.contains('off');

  static VoiceAction _setting(String name, bool enabled) => VoiceAction(
        type: VoiceActionType.deviceSetting,
        settingName: name,
        enabled: enabled,
        reason: 'device_parser',
      );

  static VoiceAction? _deviceSetting(String text) {
    // Volume first: "علي الصوت" must not be read as opening anything.
    if (text.contains('الصوت') &&
        (text.contains('علي') ||
            text.contains('ارفع') ||
            text.contains('زود') ||
            text.contains('وطي') ||
            text.contains('نقص') ||
            text.contains('اخفض'))) {
      final down = text.contains('وطي') ||
          text.contains('نقص') ||
          text.contains('اخفض');
      return _setting(down ? 'volumeDown' : 'volumeUp', true);
    }
    if (text.contains('الكشاف') || text.contains('torch') || text.contains('flashlight')) {
      return _setting('torch', !_turningOff(text));
    }
    if (text.contains('الواي فاي') || text.contains('وايفاي') || text.contains('wifi')) {
      return _setting('wifi', !_turningOff(text));
    }
    if (text.contains('البلوتوث') || text.contains('bluetooth')) {
      return _setting('bluetooth', !_turningOff(text));
    }
    if (text.contains('وضع الطيران') || text.contains('الطيران') && text.contains('شغل')) {
      return _setting('airplane', !_turningOff(text));
    }
    return null;
  }

  static VoiceAction? _globalAction(String text, List<String> tokens) {
    VoiceAction global(String name) => VoiceAction(
          type: VoiceActionType.deviceGlobal,
          control: name,
          reason: 'device_parser',
        );

    // Lock the phone: "اقفل التليفون" — handled before the generic settings
    // branch can read "اقفل" as turning something off.
    if (text.contains('اقفل التليفون') ||
        text.contains('اقفل الشاشه') ||
        text.contains('lock screen') ||
        text.contains('lock the phone')) {
      return global('lockScreen');
    }
    if (text.contains('التطبيقات المفتوحه') ||
        text.contains('التطبيقات الاخيره') ||
        text.contains('recent apps')) {
      return global('recents');
    }
    // Back: "ارجع" / "ارجع خطوه" / "دوس الرجوع". Bare "رجع" is left to the
    // in-app resume path ("رجّع القراءة"), so it is deliberately not matched.
    if (tokens.first == 'ارجع' ||
        text.contains('زرار الرجوع') ||
        text.contains('دوس الرجوع') ||
        text == 'back' ||
        text.startsWith('go back')) {
      return global('back');
    }
    return null;
  }

  static VoiceAction? _openApp(
    List<String> tokens,
    List<String> original,
    String text,
  ) {
    const openers = {'افتح', 'افتحلي', 'شغل', 'شغلي', 'فتح', 'open', 'launch'};
    if (tokens.isEmpty || !openers.contains(tokens.first)) return null;

    var skip = 1;
    // "افتح تطبيق واتساب" — the word تطبيق is plumbing, not part of the name.
    if (tokens.length > 1 && tokens[1] == 'تطبيق') skip = 2;
    if (tokens.length <= skip) return null;

    final spokenName = tokens.sublist(skip).join(' ');
    if (_inAppDestinations.contains(spokenName)) return null;

    // The app name as the user said it (original spelling), when token counts
    // line up; otherwise the normalised remainder still resolves in Kotlin,
    // which folds the same letter variants before comparing labels.
    final originalName = original.length > skip
        ? original.sublist(skip).join(' ')
        : spokenName;
    return VoiceAction(
      type: VoiceActionType.openApp,
      appName: originalName.trim(),
      reason: 'device_parser',
    );
  }
}
