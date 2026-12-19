import 'package:flutter/material.dart';

/// Plum ink, lilac and fresh mint. The original token names are retained
/// for screen compatibility. Light backgrounds use the deep violet link ink.
class AppColors {
  AppColors._();

  // --- Surfaces (ink → plum) ---
  static const Color bg = Color(0xFF100E17);
  static const Color surface = Color(0xFF1C1926);
  static const Color surfaceHigh = Color(0xFF282435);
  static const Color border = Color(0xFF3B354B);

  /// Hairline used on raised surfaces: brighter than [border], still AA over
  /// [surfaceHigh] because it is decoration, never text.
  static const Color borderHi = Color(0xFF594F6F);

  // --- Accents ---
  static const Color cyan = Color(0xFFC7ABFF);
  static const Color blue = Color(0xFF7241C6);
  static const Color royal = Color(0xFF55289C);
  static const Color ice = Color(0xFFE3D5FF);
  static const Color emerald = Color(0xFF75EDBC);
  static const Color amber = Color(0xFFFFC275);
  static const Color coral = Color(0xFFFF838E);

  // --- Text ---
  static const Color textHi = Color(0xFFFBF9FF);
  static const Color textMid = Color(0xFFE3DEEE);
  static const Color textLow = Color(0xFFBFB6D1);

  /// Light-mode equivalents, still on-brand, for the user who switches explicitly
  /// in Settings. Same components and hierarchy, inverted surfaces.
  static const Color bgLight = Color(0xFFF8F6FF);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceHighLight = Color(0xFFEDE9F7);
  static const Color borderLight = Color(0xFFD5CEE4);
  static const Color textHiLight = Color(0xFF1C142A);
  static const Color textMidLight = Color(0xFF453958);
  static const Color textLowLight = Color(0xFF584D6B);

  // --- Back-compat aliases used across the existing screens ---
  static const Color brand = cyan;
  static const Color brandDark = blue;
  static const Color accent = emerald;
  static const Color danger = coral;
  static const Color warning = amber;
  static const Color cardDark = surface;
  static const Color textDark = textHi;
  static const Color mutedDark = textLow;
  static const Color cardLight = surfaceLight;
  static const Color textLight = textHiLight;
  static const Color mutedLight = textLowLight;
  static const Color surfaceDark = bg;

  /// Glow used behind hero graphics and the listening ring. Cheap, one per screen.
  static List<BoxShadow> glow(Color color, {double blur = 28, double alpha = 0.35}) => [
        BoxShadow(
          color: color.withValues(alpha: alpha),
          blurRadius: blur,
          spreadRadius: 1,
        ),
      ];

  /// Elevation inside a dark UI: a raised surface plus a hairline border reads as
  /// depth where a shadow would be invisible.
  static List<BoxShadow> elevation = [
    BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 12, offset: const Offset(0, 4)),
  ];

  /// Depth model for 3D-style buttons: a solid darker lip, never a soft shadow.
  static Color lip(Color face) => Color.lerp(face, Colors.black, 0.35)!;

  /// The accent ramp: lilac at the light end, purple at the deep end. One
  /// hue family so the whole app reads as a single material.
  // Dark labels stay legible across the full button, not just its light edge.
  static const actionGradient = LinearGradient(colors:[Color(0xFFDBBFFF),Color(0xFFBFADFF)]);
  static Color linkOf(BuildContext context) => _isLight(context) ? royal : cyan;
  static const LinearGradient brandGradient = LinearGradient(
    colors: [cyan, blue],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// The same ramp, quieter, for large surfaces (hero cards, headers) where the
  /// full-strength gradient would compete with the text sitting on it.
  static const LinearGradient brandGradientSoft = LinearGradient(
    colors: [Color(0xFF3A2850), Color(0xFF1D1529)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Jewel accent for the emblem and the listening ring.
  static const LinearGradient jewelGradient = LinearGradient(
    colors: [ice, cyan, royal],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient emeraldGradient = LinearGradient(
    colors: [Color(0xFFAEFADB), emerald],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient hazardGradient = LinearGradient(
    colors: [amber, coral],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient surfaceGradient = LinearGradient(
    colors: [surface, bg],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  // --- Theme-aware resolution -------------------------------------------------
  //
  // The constants above are the dark design. Components used to read them
  // directly, which meant Light mode drew dark cards on a light page: the
  // surfaces were inverted by the ThemeData but every widget was not. These
  // accessors read the active brightness instead, so one widget tree renders
  // correctly in both.

  static bool _isLight(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light;

  static Color bgOf(BuildContext c) => _isLight(c) ? bgLight : bg;
  static Color surfaceOf(BuildContext c) => _isLight(c) ? surfaceLight : surface;
  static Color surfaceHighOf(BuildContext c) =>
      _isLight(c) ? surfaceHighLight : surfaceHigh;
  static Color borderOf(BuildContext c) => _isLight(c) ? borderLight : border;
  static Color textHiOf(BuildContext c) => _isLight(c) ? textHiLight : textHi;
  static Color textMidOf(BuildContext c) => _isLight(c) ? textMidLight : textMid;
  static Color textLowOf(BuildContext c) => _isLight(c) ? textLowLight : textLow;
}

class AppSpacing {
  AppSpacing._();
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;

  /// 20px rounded corners across every card, sheet and button.
  static const double radius = 20;
  static const double radiusSm = 14;
  static const double radiusLg = 28;

  /// Minimum touch target. Material asks for 48; a user who cannot see the control
  /// is aiming by memory, so this design uses 56 everywhere.
  static const double touch = 56;

  static BorderRadius get cardRadius => BorderRadius.circular(radius);
  static BorderRadius get chipRadius => BorderRadius.circular(radiusSm);

  static EdgeInsets get cardPadding => const EdgeInsets.all(18);
  static EdgeInsets get screenPadding => const EdgeInsets.fromLTRB(18, 12, 18, 24);
}

class AppTypography {
  AppTypography._();

  /// Arabic needs taller lines than Latin: the same 1.4 that reads well in English
  /// clips diacritics and makes long sentences hard to track.
  static const double bodyHeight = 1.65;
  static const double titleHeight = 1.35;

  static const TextStyle display = TextStyle(
    fontFamily: 'Cairo',
    fontSize: 30,
    height: titleHeight,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
  );

  static const TextStyle title = TextStyle(
    fontFamily: 'Cairo',
    fontSize: 22,
    height: titleHeight,
    fontWeight: FontWeight.w700,
  );

  static const TextStyle section = TextStyle(
    fontFamily: 'Cairo',
    fontSize: 17,
    height: titleHeight,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.1,
  );

  static const TextStyle body = TextStyle(
    fontFamily: 'Cairo',
    fontSize: 16,
    height: bodyHeight,
    fontWeight: FontWeight.w500,
  );

  static const TextStyle bodySmall = TextStyle(
    fontFamily: 'Cairo',
    fontSize: 14.5,
    height: bodyHeight,
    fontWeight: FontWeight.w500,
  );

  static const TextStyle label = TextStyle(
    fontFamily: 'Cairo',
    fontSize: 15,
    height: 1.25,
    fontWeight: FontWeight.w600,
  );

  /// Smallest step in the hierarchy: still 13px with a 1.4 line so Arabic stays
  /// legible — this is the floor for anything a user must read.
  static const TextStyle labelSmall = TextStyle(
    fontFamily: 'Cairo',
    fontSize: 13,
    height: 1.4,
    fontWeight: FontWeight.w600,
  );

  static const TextStyle button = TextStyle(
    fontFamily: 'Cairo',
    fontSize: 17,
    height: 1.2,
    fontWeight: FontWeight.w700,
  );
}

class AppTheme {
  AppTheme._();

  /// Dark first: this is the app's design and its default.
  static ThemeData dark() => _base(brightness: Brightness.dark);

  /// The explicit-in-Settings alternative. Same components, same hierarchy, same
  /// contrast discipline — only the surfaces invert.
  static ThemeData light() => _base(brightness: Brightness.light);

  static ThemeData _base({required Brightness brightness}) {
    final isDark = brightness == Brightness.dark;
    final bg = isDark ? AppColors.bg : AppColors.bgLight;
    final surface = isDark ? AppColors.surface : AppColors.surfaceLight;
    final surfaceHigh = isDark ? AppColors.surfaceHigh : AppColors.surfaceHighLight;
    final border = isDark ? AppColors.border : AppColors.borderLight;
    final textHi = isDark ? AppColors.textHi : AppColors.textHiLight;
    final textMid = isDark ? AppColors.textMid : AppColors.textMidLight;
    final inkAccent = isDark ? AppColors.cyan : AppColors.royal;
    final textLow = isDark ? AppColors.textLow : AppColors.textLowLight;

    final scheme = ColorScheme(
      brightness: brightness,
      primary: inkAccent,
      onPrimary: isDark ? const Color(0xFF04121F) : Colors.white,
      primaryContainer: AppColors.blue,
      onPrimaryContainer: Colors.white,
      secondary: AppColors.emerald,
      onSecondary: const Color(0xFF04160F),
      tertiary: AppColors.amber,
      onTertiary: const Color(0xFF1A1204),
      error: AppColors.coral,
      onError: AppColors.bg,
      surface: surface,
      onSurface: textHi,
      surfaceContainerHighest: surfaceHigh,
      onSurfaceVariant: textMid,
      outline: border,
      outlineVariant: border,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: textHi,
      onInverseSurface: bg,
      inversePrimary: AppColors.blue,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      fontFamily: 'Cairo',
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
    );

    final textTheme = base.textTheme
        .apply(bodyColor: textHi, displayColor: textHi, fontFamily: 'Cairo')
        .copyWith(
          displaySmall: AppTypography.display.copyWith(color: textHi),
          titleLarge: AppTypography.title.copyWith(color: textHi),
          titleMedium: AppTypography.section.copyWith(color: textHi),
          titleSmall: AppTypography.label.copyWith(color: textMid),
          bodyLarge: AppTypography.body.copyWith(color: textMid),
          bodyMedium: AppTypography.bodySmall.copyWith(color: textMid),
          bodySmall: AppTypography.bodySmall.copyWith(color: textLow, fontSize: 13.5),
          labelLarge: AppTypography.label.copyWith(color: textHi),
          labelMedium: AppTypography.label.copyWith(color: textMid, fontSize: 13.5),
          labelSmall: AppTypography.label.copyWith(color: textLow, fontSize: 12.5),
        );

    return base.copyWith(
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: textHi,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        toolbarHeight: 68,
        titleTextStyle: AppTypography.section.copyWith(color: textHi, fontSize: 19),
        iconTheme: IconThemeData(color: textHi, size: 26),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppSpacing.cardRadius,
          side: BorderSide(color: border),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          side: BorderSide(color: border),
        ),
        titleTextStyle: AppTypography.section.copyWith(color: textHi, fontSize: 19),
        contentTextStyle: AppTypography.body.copyWith(color: textMid),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: surface,
        elevation: 0,
        showDragHandle: true,
        dragHandleColor: textLow,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppSpacing.radiusLg)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: surfaceHigh,
        contentTextStyle: AppTypography.body.copyWith(color: textHi),
        actionTextColor: inkAccent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          side: BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? AppColors.surfaceHigh : AppColors.surfaceLight,
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
        hintStyle: AppTypography.body.copyWith(color: textLow),
        labelStyle: AppTypography.label.copyWith(color: textMid),
        floatingLabelStyle: AppTypography.label.copyWith(color: inkAccent),
        prefixIconColor: textLow,
        suffixIconColor: textMid,
        border: _inputBorder(border),
        enabledBorder: _inputBorder(textLow),
        // The focus ring is how a low-vision user knows where typing goes.
        focusedBorder: _inputBorder(inkAccent, width: 2.5),
        errorBorder: _inputBorder(AppColors.coral),
        focusedErrorBorder: _inputBorder(AppColors.coral, width: 2),
        errorMaxLines: 4,
        errorStyle: AppTypography.bodySmall.copyWith(color: isDark ? const Color(0xFFFF968F) : const Color(0xFFAD1D24)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(56,AppSpacing.touch)),
          backgroundColor: const WidgetStatePropertyAll(AppColors.cyan),
          foregroundColor: const WidgetStatePropertyAll(Color(0xFF04121F)),
          overlayColor: WidgetStatePropertyAll(Colors.black.withValues(alpha: 0.08)),
          textStyle: WidgetStatePropertyAll(AppTypography.button),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radius)),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(56,AppSpacing.touch)),
          foregroundColor: WidgetStatePropertyAll(textHi),
          side: WidgetStatePropertyAll(BorderSide(color: border, width: 1.4)),
          textStyle: WidgetStatePropertyAll(AppTypography.button),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radius)),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(56, AppSpacing.touch)),
          foregroundColor: WidgetStatePropertyAll(inkAccent),
          textStyle: WidgetStatePropertyAll(AppTypography.label),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusSm)),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(52, 52)),
          iconSize: const WidgetStatePropertyAll(26),
          foregroundColor: WidgetStatePropertyAll(textHi),
        ),
      ),
      listTileTheme: ListTileThemeData(
        minVerticalPadding: 14,
        iconColor: inkAccent,
        textColor: textHi,
        titleTextStyle: AppTypography.label.copyWith(color: textHi),
        subtitleTextStyle: AppTypography.bodySmall.copyWith(color: textLow),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusSm)),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: surfaceHigh,
        selectedColor: AppColors.cyan.withValues(alpha: 0.18),
        side: BorderSide(color: border),
        labelStyle: AppTypography.label.copyWith(color: textHi, fontSize: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusSm)),
      ),
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 24),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: inkAccent,
        linearTrackColor: surfaceHigh,
        circularTrackColor: surfaceHigh,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Colors.white : textLow,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppColors.emerald : surfaceHigh,
        ),
        trackOutlineColor: WidgetStatePropertyAll(textLow),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppColors.emerald : Colors.transparent,
        ),
        side: BorderSide(color: textLow, width: 1.6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? inkAccent : textLow,
        ),
      ),
      sliderTheme: base.sliderTheme.copyWith(
        activeTrackColor: AppColors.cyan,
        inactiveTrackColor: surfaceHigh,
        thumbColor: AppColors.cyan,
        valueIndicatorColor: surfaceHigh,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isDark ? AppColors.surface : AppColors.surfaceLight,
        surfaceTintColor: Colors.transparent,
        indicatorColor: inkAccent,
        elevation: 0,
        height: 78,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => AppTypography.label.copyWith(
            fontSize: 13.5,
            color: states.contains(WidgetState.selected) ? inkAccent : textLow,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 26,
            color: states.contains(WidgetState.selected) ? scheme.onPrimary : textLow,
          ),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: surfaceHigh,
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          border: Border.all(color: border),
        ),
        textStyle: AppTypography.bodySmall.copyWith(color: textHi),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaceHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          side: BorderSide(color: border),
        ),
        textStyle: AppTypography.label.copyWith(color: textHi),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? AppColors.cyan : AppColors.textMid,
          ),
          backgroundColor: const WidgetStatePropertyAll(AppColors.surfaceHigh),
          textStyle: WidgetStatePropertyAll(AppTypography.label),
          side: const WidgetStatePropertyAll(BorderSide(color: AppColors.border)),
        ),
      ),
      bannerTheme: MaterialBannerThemeData(
        backgroundColor: surfaceHigh,
        contentTextStyle: AppTypography.body.copyWith(color: textHi),
      ),
      drawerTheme: DrawerThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent),
    );
  }

  static OutlineInputBorder _inputBorder(Color color, {double width = 1.4}) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        borderSide: BorderSide(color: color, width: width),
      );
}
