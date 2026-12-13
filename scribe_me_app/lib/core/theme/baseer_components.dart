import 'dart:async';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'baseer_graphics.dart';
import '../services/voice_ui_service.dart';

/// The shared building blocks of the Baseer UI.
///
/// Every one of them carries two things the app cannot do without:
///  * a touch target of at least [AppSpacing.touch] (56dp) — a blind user aims by
///    memory, not by looking;
///  * a spoken label + Arabic `Semantics`, announced through [VoiceUiService] on
///    tap and exposed to TalkBack.
///
/// Screens therefore get voice guidance by *using* these widgets rather than by
/// remembering to add it.

VoiceUiService? _voice() {
  try {
    return VoiceUiService.current;
  } on Object catch (_) {
    return null;
  }
}

/// Speaks a control's name and role, then runs its action — the same contract as
/// [AccessibleControl], shared by all components here.
Future<void> speakControl(
  String label, {
  String role = 'زر',
  VoidCallback? action,
}) async {
  final voice = _voice();
  if (voice != null) {
    unawaited(voice.announceControl(label, role: role));
  }
  action?.call();
}

/// The card surface: 20px corners, hairline border, one level of elevation.
class BaseerCard extends StatelessWidget {
  const BaseerCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding,
    this.gradient,
    this.borderColor,
    this.glow,
    this.semanticLabel,
    this.speakLabel,
    this.margin,
    this.radius = AppSpacing.radius,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets? padding;
  final Gradient? gradient;
  final Color? borderColor;
  final Color? glow;
  final String? semanticLabel;

  /// What to say when tapped. Defaults to [semanticLabel].
  final String? speakLabel;
  final EdgeInsets? margin;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: gradient == null ? AppColors.surfaceOf(context) : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: borderColor ?? AppColors.borderOf(context),
          width: 1,
        ),
        boxShadow: glow == null ? AppColors.elevation : AppColors.glow(glow!),
      ),
      child: Padding(padding: padding ?? AppSpacing.cardPadding, child: child),
    );

    void activate() =>
        speakControl(speakLabel ?? semanticLabel ?? '', action: onTap);
    final tappable = onTap == null
        ? Semantics(container: true, label: semanticLabel, child: surface)
        : Semantics(
            container: true,
            button: true,
            label: semanticLabel,
            onTap: activate,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                excludeFromSemantics: true,
                onTap: activate,
                borderRadius: BorderRadius.circular(radius),
                child: surface,
              ),
            ),
          );

    return margin == null
        ? tappable
        : Padding(padding: margin!, child: tappable);
  }
}

/// The one primary call-to-action per screen: 56dp tall, gradient, spoken.
class BaseerPrimaryButton extends StatelessWidget {
  const BaseerPrimaryButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.gradient,
    this.loading = false,
    this.tone = BaseerButtonTone.primary,
    this.speakLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Gradient? gradient;
  final bool loading;
  final BaseerButtonTone tone;
  final String? speakLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final (Gradient? face, Color fg, Color borderColor) = switch (tone) {
      BaseerButtonTone.primary => (
        gradient ?? AppColors.actionGradient,
        const Color(0xFF04121F),
        Colors.transparent,
      ),
      BaseerButtonTone.danger => (
        AppColors.hazardGradient,
        const Color(0xFF1A0603),
        Colors.transparent,
      ),
      BaseerButtonTone.quiet => (
        null,
        AppColors.textHiOf(context),
        AppColors.borderOf(context),
      ),
    };

    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          excludeFromSemantics: true,
          onTap: enabled
              ? () => speakControl(speakLabel ?? label, action: onPressed)
              : null,
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          child: Semantics(
            button: true,
            enabled: enabled,
            label: label,
            container: true,
            excludeSemantics: true,
            onTap: enabled
                ? () => speakControl(speakLabel ?? label, action: onPressed)
                : null,
            liveRegion: loading,
            value: loading
                ? (Localizations.localeOf(context).languageCode == 'ar'
                      ? 'جارٍ التنفيذ'
                      : 'Loading')
                : null,
            child: Container(
              constraints: const BoxConstraints(minHeight: AppSpacing.touch),
              decoration: BoxDecoration(
                color: tone == BaseerButtonTone.quiet
                    ? AppColors.surfaceHighOf(context)
                    : null,
                gradient: face,
                borderRadius: BorderRadius.circular(AppSpacing.radius),
                border: Border.all(color: borderColor),
                boxShadow: enabled && tone != BaseerButtonTone.quiet
                    ? AppColors.glow(
                        tone == BaseerButtonTone.danger
                            ? AppColors.coral
                            : AppColors.cyan,
                        blur: 14,
                        alpha: 0.12,
                      )
                    : null,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (loading)
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: fg,
                      ),
                    )
                  else if (icon != null)
                    Icon(icon, size: 24, color: fg),
                  if (loading || icon != null) const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      label,
                      style: AppTypography.button.copyWith(color: fg),
                      textAlign: TextAlign.center,
                      softWrap: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum BaseerButtonTone { primary, danger, quiet }

/// A large, unmissable action card — the pattern used for "رفع ملف PDF",
/// "مسح صورة", "وضع المشي".
class BaseerHeroActionTile extends StatelessWidget {
  const BaseerHeroActionTile({
    super.key,
    required this.title,
    required this.icon,
    this.subtitle,
    this.onTap,
    this.gradient,
    this.badge,
    this.active = false,
    this.speakLabel,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onTap;
  final Gradient? gradient;
  final String? badge;

  /// Active state gets an emerald border and a filled badge: colour plus shape,
  /// never colour alone.
  final bool active;
  final String? speakLabel;

  @override
  Widget build(BuildContext context) {
    final accent = gradient ?? AppColors.brandGradient;
    return BaseerCard(
      onTap: onTap,
      speakLabel: speakLabel ?? title,
      borderColor: active ? AppColors.emerald : AppColors.borderOf(context),
      glow: active ? AppColors.emerald : null,
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 52, height: 52,
            decoration: BoxDecoration(
              color: active || accent == AppColors.emeraldGradient ? AppColors.emerald :
                  accent == AppColors.hazardGradient ? AppColors.amber : AppColors.cyan,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, color: AppColors.bg, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.section.copyWith(
                    color: AppColors.textHiOf(context),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitle!,
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.textLowOf(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (badge != null)
            BaseerPill(
              label: badge!,
              color: active ? AppColors.emerald : AppColors.cyan,
            )
          else
            Icon(
              Directionality.of(context) == TextDirection.rtl
                  ? Icons.chevron_left_rounded
                  : Icons.chevron_right_rounded,
              color: AppColors.textLowOf(context),
              size: 26,
            ),
        ],
      ),
    );
  }
}

/// The gradient icon plate used by hero tiles, settings rows and list items.
class BaseerIconBadge extends StatelessWidget {
  const BaseerIconBadge({
    super.key,
    required this.icon,
    this.gradient,
    this.color,
    this.size = 48,
    this.iconSize,
  });

  final IconData icon;
  final Gradient? gradient;
  final Color? color;
  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final face = color ?? AppColors.cyan;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient:
            gradient ??
            LinearGradient(
              colors: [
                face.withValues(alpha: 0.28),
                face.withValues(alpha: 0.12),
              ],
            ),
        color: gradient == null ? face.withValues(alpha: 0.16) : null,
        borderRadius: BorderRadius.circular(size * 0.32),
        border: Border.all(color: face.withValues(alpha: 0.45)),
      ),
      child: Icon(icon, size: iconSize ?? size * 0.5, color: face),
    );
  }
}

/// A section heading with the Arabic type hierarchy applied consistently.
class BaseerSectionHeader extends StatelessWidget {
  const BaseerSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
    child: Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 20, color: AppColors.linkOf(context)),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: AppTypography.section.copyWith(
                    color: AppColors.textHiOf(context),
                  ),
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.textLowOf(context),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}

/// A small state/count chip ("PDF", "٤ صفحات", "تاريخ").
class BaseerPill extends StatelessWidget {
  const BaseerPill({
    super.key,
    required this.label,
    this.color,
    this.icon,
    this.filled = false,
  });

  final String label;
  final Color? color;
  final IconData? icon;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final face = color ?? AppColors.linkOf(context);
    final ink = filled
        ? AppColors.bg
        : Theme.of(context).brightness == Brightness.light
        ? AppColors.textHiLight
        : face;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: face.withValues(alpha: filled ? 0.9 : 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: face.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: ink),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: AppTypography.label.copyWith(fontSize: 13, color: ink),
          ),
        ],
      ),
    );
  }
}

/// The progress bar with an Arabic "صفحة X من Y" label above it.
class BaseerProgressBar extends StatelessWidget {
  const BaseerProgressBar({
    super.key,
    required this.value,
    this.label,
    this.color,
  });

  /// 0..1
  final double value;
  final String? label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final face = color ?? AppColors.cyan;
    return Semantics(
      label: label,
      container: true,
      excludeSemantics: true,
      value: '${(value * 100).round()}%',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null) ...[
            Text(
              label!,
              style: AppTypography.bodySmall.copyWith(
                color: AppColors.textMidOf(context),
              ),
            ),
            const SizedBox(height: 8),
          ],
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: value.clamp(0, 1)),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              builder: (context, animated, _) => LinearProgressIndicator(
                value: animated,
                minHeight: 10,
                color: face,
                backgroundColor: AppColors.surfaceHighOf(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The illustrated empty state used by File History, People, Chat and search.
class BaseerEmptyState extends StatelessWidget {
  const BaseerEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: message == null ? title : '$title. $message',
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 104,
            height: 104,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AppColors.cyan.withValues(alpha: 0.22),
                  AppColors.surfaceOf(context).withValues(alpha: 0.0),
                ],
              ),
              border: Border.all(color: AppColors.borderOf(context)),
            ),
            child: Icon(icon, size: 44, color: AppColors.cyan),
          ),
          const SizedBox(height: 22),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTypography.section.copyWith(
              color: AppColors.textHiOf(context),
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: 10),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: AppTypography.body.copyWith(
                color: AppColors.textLowOf(context),
              ),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 24), action!],
        ],
      ),
    ),
  );
}

/// The app's bottom sheet: dark, rounded, drag handle, and it **announces its own
/// title and options** — a sheet that appears silently is a wall for a blind user.
class BaseerBottomSheet extends StatelessWidget {
  const BaseerBottomSheet({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  static Future<T?> show<T>(
    BuildContext context, {
    required String title,
    String? subtitle,
    required List<Widget> children,
  }) {
    final voice = _voice();
    if (voice != null) {
      unawaited(
        voice.announceOptions([
          if (subtitle != null) subtitle,
          title,
          'اضغط على أي خيار للتنفيذ',
        ], heading: title),
      );
    }
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceOf(context),
      builder: (_) => BaseerBottomSheet(
        title: title,
        subtitle: subtitle,
        children: children,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: AppTypography.section.copyWith(
                color: AppColors.textHiOf(context),
              ),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(
              subtitle!,
              style: AppTypography.bodySmall.copyWith(
                color: AppColors.textLowOf(context),
              ),
            ),
          ],
          const SizedBox(height: 18),
          ...children,
        ],
      ),
    ),
  );
}

/// A settings row: icon badge + name + description + trailing control.
class BaseerSettingsRow extends StatelessWidget {
  const BaseerSettingsRow({
    super.key,
    required this.title,
    required this.icon,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.color,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => BaseerCard(
    onTap: onTap,
    semanticLabel: title,
    speakLabel: title,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    margin: const EdgeInsets.only(bottom: 12),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        children: [
          BaseerIconBadge(icon: icon, color: color, size: 44),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.label.copyWith(
                    color: AppColors.textHiOf(context),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.textLowOf(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
        ],
      ),
    ),
  );
}

/// The vibration test, as a card: tapping it fires the real native pulse and the
/// graphic sweeps while it fires, so a sighted helper can see that the test ran
/// and a blind user feels it.
///
/// The animation is bound to the actual action rather than running on its own —
/// a pulse graphic that animates while nothing happens is a lie.
class BaseerVibrationTest extends StatefulWidget {
  const BaseerVibrationTest({
    super.key,
    required this.label,
    required this.speakLabel,
    required this.onTest,
  });

  final String label;
  final String speakLabel;
  final Future<void> Function() onTest;

  @override
  State<BaseerVibrationTest> createState() => _BaseerVibrationTestState();
}

class _BaseerVibrationTestState extends State<BaseerVibrationTest> {
  bool _testing = false;

  Future<void> _run() async {
    if (_testing) return;
    setState(() => _testing = true);
    try {
      await widget.onTest();
    } on Object catch (_) {
      // A device without a vibrator motor is a fact, not an error: the switch and
      // the spoken confirmation still tell the user what happened.
    }
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted) setState(() => _testing = false);
  }

  @override
  Widget build(BuildContext context) => BaseerCard(
    onTap: _run,
    semanticLabel: widget.label,
    speakLabel: widget.speakLabel,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    margin: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        SonarRadarPulse(
          active: _testing,
          size: 48,
          color: _testing ? AppColors.emerald : AppColors.textLowOf(context),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.label,
                style: AppTypography.label.copyWith(
                  color: AppColors.textHiOf(context),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _testing ? 'جارٍ الاهتزاز الآن' : 'اضغط للتجربة',
                style: AppTypography.bodySmall.copyWith(
                  color: _testing
                      ? AppColors.emerald
                      : AppColors.textLowOf(context),
                ),
              ),
            ],
          ),
        ),
        Icon(
          _testing ? Icons.vibration : Icons.touch_app_outlined,
          color: _testing ? AppColors.emerald : AppColors.textLowOf(context),
        ),
      ],
    ),
  );
}

/// A message bubble for the Chat screen (and any conversational list).
class BaseerBubble extends StatelessWidget {
  const BaseerBubble({
    super.key,
    required this.text,
    required this.fromUser,
    this.pending = false,
  });

  final String text;
  final bool fromUser;
  final bool pending;

  @override
  Widget build(BuildContext context) => Align(
    alignment: fromUser
        ? AlignmentDirectional.centerEnd
        : AlignmentDirectional.centerStart,
    child: Semantics(
      label: fromUser ? 'رسالتك: $text' : 'بصير: $text',
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: fromUser ? null : AppColors.surfaceHighOf(context),
          gradient: fromUser ? AppColors.brandGradient : null,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(AppSpacing.radius),
            topRight: const Radius.circular(AppSpacing.radius),
            bottomLeft: Radius.circular(fromUser ? AppSpacing.radius : 6),
            bottomRight: Radius.circular(fromUser ? 6 : AppSpacing.radius),
          ),
          border: Border.all(
            color: fromUser ? Colors.transparent : AppColors.borderOf(context),
          ),
        ),
        child: pending
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppColors.cyan,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    text,
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.textMidOf(context),
                    ),
                  ),
                ],
              )
            : Text(
                text,
                style: AppTypography.body.copyWith(
                  color: fromUser
                      ? const Color(0xFF04121F)
                      : AppColors.textHiOf(context),
                ),
              ),
      ),
    ),
  );
}
