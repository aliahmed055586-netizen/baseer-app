import 'package:flutter/widgets.dart';

import '../config/app_config.dart';

/// What to say when a screen appears: its name, and the actions available on it.
class ScreenAnnouncement {
  const ScreenAnnouncement(this.name, this.summary, {this.options = const []});

  final String name;
  final String summary;

  /// The concrete actions, spoken as "الخيارات المتاحة: …".
  final List<String> options;
}

/// Arabic screen/tab announcements for the whole app.
///
/// Central on purpose: a blind user's orientation depends on hearing *where they
/// are and what they can do*, and a per-screen `initState` call is exactly the
/// thing that gets forgotten when a screen is added. Routes are keyed by the same
/// constants the router uses.
class ScreenAnnouncements {
  ScreenAnnouncements._();

  static const List<String> tabNames = [
    'الرئيسية',
    'صور واقرأ',
    'المساعد المباشر',
    'حسابي',
  ];

  static const List<ScreenAnnouncement> tabs = [
    ScreenAnnouncement(
      'الرئيسية',
      'افتح كتاب أو صورة واسمع النص. شغّل الأوامر الصوتية من زر الميكروفون.',
      options: [
        'افتح كتاب',
        'اختر صورة',
        'صوّر ورقة',
        'اقرألي الملف',
        'لخّصلي الملف',
      ],
    ),
    ScreenAnnouncement(
      'صور واقرأ',
      'صوّر أي ورقة وأقراها لك.',
      options: ['التقاط صورة', 'اختيار من المعرض', 'اقرأ النص'],
    ),
    ScreenAnnouncement(
      'المساعد المباشر',
      'هقولك اللي قدامك أول بأول، وأقرا أي نص.',
      options: ['ابدأ البث', 'وضع المشي', 'الاستماع', 'إوقف السرد'],
    ),
    ScreenAnnouncement(
      'حسابي',
      'بياناتك وإعدادات التطبيق.',
      options: ['الإعدادات', 'تواصل مع الإدارة', 'الاشتراك', 'تسجيل الخروج'],
    ),
  ];

  static const Map<String, ScreenAnnouncement> routes = {
    '/login': ScreenAnnouncement(
      'تسجيل الدخول',
      'أدخل بريدك وكلمة المرور للدخول.',
      options: [
        'البريد الإلكتروني',
        'كلمة المرور',
        'تسجيل الدخول',
        'إنشاء حساب',
      ],
    ),
    '/SignUpScreen': ScreenAnnouncement(
      'إنشاء حساب',
      'أنشئ حساباً جديداً.',
      options: ['الاسم', 'البريد الإلكتروني', 'كلمة المرور', 'إنشاء الحساب'],
    ),
    '/forgotPassword': ScreenAnnouncement(
      'استعادة كلمة المرور',
      'أدخل بريدك لإرسال رابط الاستعادة.',
      options: ['البريد الإلكتروني', 'إرسال'],
    ),
    '/sessionRecovery': ScreenAnnouncement(
      'استعادة الجلسة',
      'انتهت صلاحية الجلسة.',
      options: ['تسجيل الدخول', 'تواصل مع الدعم'],
    ),
    '/onboarding': ScreenAnnouncement(
      'الترحيب',
      'تعريف سريع بالتطبيق ثم اختيار اللغة.',
      options: ['التالي', 'تخطي', 'اختيار اللغة'],
    ),
    '/navBar': ScreenAnnouncement('الرئيسية', 'التنقل بين أقسام التطبيق.'),
    '/fileHistory': ScreenAnnouncement(
      'الملفات المحفوظة',
      'كل الملفات اللي فتحتها قبل كده.',
      options: ['افتح ملف', 'اقرألي', 'احذف'],
    ),
    '/settings': ScreenAnnouncement(
      'الإعدادات',
      'كل إعدادات التطبيق في مكان واحد.',
      options: [
        'الوضع الليلي',
        'اللغة',
        'محرّك الرؤية',
        'تنبيهات الاهتزاز',
        'النطق التلقائي للأزرار والشاشات',
        'الاستماع الدائم',
      ],
    ),
    '/people': ScreenAnnouncement(
      'الأشخاص',
      'الأشخاص الذين يعرفهم التطبيق.',
      options: ['إضافة شخص', 'تعديل', 'حذف'],
    ),
    '/guidedCamera': ScreenAnnouncement(
      'الكاميرا الموجّهة',
      'التقاط صورة بمساعدة صوتية.',
      options: ['التقاط', 'إلغاء'],
    ),
    '/glassesSetup': ScreenAnnouncement(
      'إعداد النظارة',
      'ربط نظارة ميتا بالمساعد.',
      options: ['بدء التسجيل', 'الخطوة التالية', 'إلغاء'],
    ),
    '/contactUs': ScreenAnnouncement(
      'اتصل بنا',
      'أرسل ملاحظاتك أو مشكلتك.',
      options: ['الإبلاغ عن مشكلة', 'اقتراح ميزة', 'واتساب'],
    ),
    '/aboutUs': ScreenAnnouncement(
      'عن التطبيق',
      'معلومات عن بصير.',
      options: ['رجوع'],
    ),
    '/console': ScreenAnnouncement(
      'لوحة المطور',
      'أدوات تشخيصية.',
      options: ['تبديل الوضع', 'السجلات', 'رجوع'],
    ),
    '/subscribation': ScreenAnnouncement(
      'الاشتراك',
      'خطط الاشتراك المتاحة.',
      options: ['الخطة الشهرية', 'الخطة السنوية', 'اشترك'],
    ),
    '/profile': ScreenAnnouncement(
      'الملف الشخصي',
      'حسابك وتسجيل الخروج.',
      options: ['تعديل الملف', 'الإعدادات', 'تسجيل الخروج'],
    ),
  };

  static ScreenAnnouncement forTab(int index) {
    if (AppConfig.standalone && index == 3) {
      return const ScreenAnnouncement(
        'حسابي',
        'استخدام بدون حساب.',
        options: ['الإعدادات'],
      );
    }
    return index >= 0 && index < tabs.length
        ? tabs[index]
        : const ScreenAnnouncement('قسم غير معروف', '');
  }

  static ScreenAnnouncement? forRoute(String? name) {
    if (name == '/navBar') return forTab(AppConfig.standalone ? 2 : 0);
    if (name == '/ResetPassword')
      return AppConfig.accounts
          ? const ScreenAnnouncement(
              'مساعدة الحساب',
              'تواصل مع الإدارة على واتساب. ما تبعتش كلمة السر لأي حد.',
              options: ['واتساب'],
            )
          : routes['/forgotPassword'];
    if (AppConfig.accounts && name == '/subscribation')
      return const ScreenAnnouncement(
        'الباقة والاستهلاك',
        'راجع استهلاك الشهر أو تواصل مع الإدارة.',
        options: ['تحديث', 'واتساب'],
      );
    if (!AppConfig.demo &&
        (name == '/glassesSetup' || name == '/subscribation')) {
      return const ScreenAnnouncement('الميزة غير متاحة حالياً', '');
    }
    return name == null ? null : routes[name];
  }
}

/// Speaks each screen as it appears, using the router rather than each screen.
///
/// A `NavigatorObserver` covers screens that are pushed later (settings, files,
/// chat) without touching their code, which is the difference between an
/// announcement layer that stays complete and one that rots.
class VoiceNavigatorObserver extends NavigatorObserver {
  VoiceNavigatorObserver(this.announce);

  /// Injected rather than looked up, so the observer stays testable.
  final void Function(ScreenAnnouncement announcement) announce;

  void _speak(Route<dynamic>? route) {
    final settings = route?.settings;
    final announcement = ScreenAnnouncements.forRoute(settings?.name);
    if (announcement != null) announce(announcement);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _speak(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    _speak(newRoute);
  }
}
