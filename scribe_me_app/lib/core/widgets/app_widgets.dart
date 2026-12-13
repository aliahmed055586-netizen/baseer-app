import 'package:flutter/material.dart';

import '../services/voice_ui_service.dart';
import '../theme/app_theme.dart';
import '../theme/baseer_components.dart';

/// The app's shared widgets, now built on the Baseer design system.
///
/// Their public API is deliberately unchanged: these are the components every
/// screen already uses, so re-implementing them here restyles the whole app at
/// once instead of screen by screen. Anything tappable speaks through
/// [VoiceUiService] and carries Arabic `Semantics`.

/// Primary action button. Same signature as before, new look: 56dp tall, 20px
/// corners, gradient face with a soft glow, and a spoken label on tap.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.loading = false,
    this.variant = AppButtonVariant.primary,
    this.depth = 5,
    this.expand = true,
    this.semanticHint,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? icon;
  final bool loading;
  final AppButtonVariant variant;

  /// Kept for source compatibility with the old 3D-lip button; the Baseer design
  /// uses a glow instead of a lip, so the value is accepted and ignored.
  final double depth;
  final bool expand;
  final String? semanticHint;

  @override
  Widget build(BuildContext context) {
    final tone = switch (variant) {
      AppButtonVariant.primary => BaseerButtonTone.primary,
      AppButtonVariant.secondary => BaseerButtonTone.primary,
      AppButtonVariant.danger => BaseerButtonTone.danger,
      AppButtonVariant.ghost => BaseerButtonTone.quiet,
    };
    final gradient = switch (variant) {
      AppButtonVariant.primary => AppColors.actionGradient,
      AppButtonVariant.secondary => AppColors.emeraldGradient,
      AppButtonVariant.danger => AppColors.hazardGradient,
      AppButtonVariant.ghost => null,
    };
    final button = BaseerPrimaryButton(
      label: label,
      icon: icon == null ? null : _iconData(),
      gradient: gradient,
      tone: tone,
      loading: loading,
      speakLabel: label,
      onPressed: onPressed,
    );
    if (expand) return button;
    return SizedBox(
      width: double.infinity,
      child: Row(children: [Flexible(child: button)]),
    );
  }

  /// `AppButton.icon` takes a `Widget`; the design system takes an `IconData`, so
  /// pull the code point back out of the caller's `Icon` rather than changing every
  /// call site.
  IconData? _iconData() {
    final widget = icon;
    if (widget is Icon) return widget.icon;
    return null;
  }
}

enum AppButtonVariant { primary, secondary, danger, ghost }

/// Card container. Delegates to [BaseerCard]; `border` maps onto the border colour.
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.md),
    this.onTap,
    this.onLongPress,
    this.border,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderSide? border;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    if (onLongPress != null) {
      // Long-press (multi-select in File History) is not part of [BaseerCard], so
      // this path keeps an InkWell and adds the spoken label itself.
      return BaseerCard(
        padding: EdgeInsets.zero,
        borderColor: border?.color,
        semanticLabel: semanticLabel,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            borderRadius: AppSpacing.cardRadius,
            child: Padding(padding: padding, child: child),
          ),
        ),
      );
    }
    return BaseerCard(
      onTap: onTap,
      padding: padding,
      borderColor: border?.color,
      semanticLabel: semanticLabel,
      speakLabel: semanticLabel,
      child: child,
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.action, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) =>
      BaseerSectionHeader(title: title, subtitle: subtitle, trailing: action);
}

class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) => Center(
        child: Semantics(
          label: message,
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              if (message != null) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: AppTypography.body.copyWith(color: AppColors.textMid),
                ),
              ],
            ],
          ),
        ),
      );
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, this.onRetry, this.retryLabel});

  final String message;
  final VoidCallback? onRetry;
  final String? retryLabel;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.coral.withValues(alpha: 0.12),
                  border: Border.all(color: AppColors.coral.withValues(alpha: 0.45)),
                ),
                child: const Icon(Icons.error_outline, size: 40, color: AppColors.coral),
              ),
              const SizedBox(height: AppSpacing.md),
              // Read aloud by TalkBack when it appears, so a failure is never silent.
              Semantics(
                liveRegion: true,
                label: message,
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: AppTypography.body.copyWith(color: AppColors.textHi),
                ),
              ),
              if (onRetry != null) ...[
                const SizedBox(height: AppSpacing.lg),
                BaseerPrimaryButton(
                  label: retryLabel ?? 'retry',
                  icon: Icons.refresh_rounded,
                  speakLabel: retryLabel ?? 'إعادة المحاولة',
                  onPressed: onRetry,
                ),
              ],
            ],
          ),
        ),
      );
}

class EmptyView extends StatelessWidget {
  const EmptyView({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: BaseerEmptyState(icon: icon, title: title, message: body, action: action),
      );
}

/// Pill used for statuses (plan badges, quota, session state).
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.color,
    this.icon,
  });

  final String label;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => BaseerPill(label: label, color: color, icon: icon);
}

/// Key/value row used by profile, plan and session summaries.
class DetailRow extends StatelessWidget {
  const DetailRow({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.trailing,
  });

  final String label;
  final String value;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '$label: $value',
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19, color: AppColors.cyan),
                const SizedBox(width: AppSpacing.sm),
              ],
              Expanded(
                child: Text(label, style: AppTypography.body.copyWith(color: AppColors.textMid)),
              ),
              Text(
                value,
                style: AppTypography.label.copyWith(color: AppColors.textHi),
              ),
              if (trailing != null) ...[const SizedBox(width: AppSpacing.sm), trailing!],
            ],
          ),
        ),
      );
}

/// Consistent app-bar action for help/onboarding overlays.
class HelpAction extends StatelessWidget {
  const HelpAction({super.key, required this.onPressed, this.tooltip});

  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: tooltip,
        child: IconButton(
          tooltip: tooltip,
          onPressed: () {
            final voice = VoiceUiService.current;
            if (voice != null && tooltip != null) {
              voice.announceControl(tooltip!, role: 'زر');
            }
            onPressed();
          },
          icon: const Icon(Icons.help_outline),
        ),
      );
}
