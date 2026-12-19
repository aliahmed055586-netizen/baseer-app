import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/platform_bridge.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/theme/baseer_graphics.dart';

/// Meta glasses setup: permission floor → registration → camera permission →
/// "all set". The frame pipeline itself lives in the native plugin and is
/// exercised through `PlatformBridge` + the mock device switch.
class GlassesSetupScreen extends StatefulWidget {
  const GlassesSetupScreen({super.key});

  static const String route = '/glassesSetup';

  @override
  State<GlassesSetupScreen> createState() => _GlassesSetupScreenState();
}

enum _StepStatus { pending, inProgress, completed, failed }

class _GlassesSetupScreenState extends State<GlassesSetupScreen> {
  _StepStatus _step1 = _StepStatus.pending;
  _StepStatus _step2 = _StepStatus.pending;
  bool _connected = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!AppConfig.demo) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prefs = getIt<PrefsService>();
      if (!prefs.glassesAllSetShown) {
        await prefs.markGlassesAllSet();
        getIt<AnalyticsService>().track(AnalyticsService.glassesAllSetShown);
      }
    });
  }

  Future<void> _runStep1() async {
    setState(() {
      _step1 = _StepStatus.inProgress;
      _busy = true;
    });
    final bridge = getIt<PlatformBridge>();
    // Registration handshake with the companion app (simulated when no hardware).
    await Future<void>.delayed(const Duration(milliseconds: 900));
    final headset = await bridge.checkBluetoothHeadset();
    if (!mounted) return;
    setState(() {
      _step1 = _StepStatus.completed;
      _connected = headset;
      _busy = false;
    });
    if (!headset) {
      _snack('glasses_not_found'.tr());
    }
  }

  Future<void> _runStep2() async {
    setState(() {
      _step2 = _StepStatus.inProgress;
      _busy = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 700));
    // This step is literally "allow camera access": ask for the real permission,
    // but never block the setup on the answer — glasses video falls back to the
    // simulated frame stream, so a denial must not strand the user here.
    final cameraGranted = await getIt<PermissionService>().ensureCamera();
    await getIt<PlatformBridge>().setBluetoothPreferred(true);
    if (!mounted) return;
    setState(() {
      _step2 = _StepStatus.completed;
      _busy = false;
      _connected = true;
    });
    _snack(cameraGranted
        ? 'glasses_all_setup_message'.tr()
        : 'glasses_camera_denied'.tr());
  }

  void _snack(String message) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    if (!AppConfig.demo) return Scaffold(appBar: AppBar(), body: Center(child: Text('live_feature_unavailable'.tr())));
    return Scaffold(
      appBar: AppBar(title: Text('glasses_setup_title'.tr())),
      body: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          // --- Connection hero ---
          BaseerCard(
            borderColor: _connected ? AppColors.emerald : null,
            glow: _connected ? AppColors.emerald : null,
            child: Column(
              children: [
                SonarRadarPulse(
                  active: _connected,
                  size: 104,
                  color: _connected ? AppColors.emerald : AppColors.cyan,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  _connected ? 'glasses_connected'.tr() : 'waiting_for_meta_glasses'.tr(),
                  textAlign: TextAlign.center,
                  style: AppTypography.section.copyWith(color: AppColors.textHi),
                ),
                if (_connected) ...[
                  const SizedBox(height: AppSpacing.sm),
                  BaseerPill(
                    label: 'ok'.tr(),
                    color: AppColors.emerald,
                    icon: Icons.check_rounded,
                    filled: true,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),

          // --- Steps ---
          _stepCard(
            index: 1,
            title: 'glasses_setup_step1_title'.tr(),
            description: 'glasses_setup_step1_desc'.tr(),
            status: _step1,
            buttonLabel: 'glasses_setup_step1_button'.tr(),
            onPressed: _busy ? null : _runStep1,
          ),
          const SizedBox(height: AppSpacing.md),
          _stepCard(
            index: 2,
            title: 'glasses_setup_step2_title'.tr(),
            description: 'glasses_setup_step2_desc'.tr(),
            status: _step2,
            buttonLabel: 'glasses_setup_step2_button'.tr(),
            onPressed: _busy || _step1 != _StepStatus.completed ? null : _runStep2,
          ),
          const SizedBox(height: AppSpacing.lg),

          // --- Usage tips / waitlist note ---
          BaseerCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const BaseerIconBadge(icon: Icons.tips_and_updates_outlined, size: 44),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'glasses_all_set_title'.tr(),
                        style: AppTypography.section.copyWith(color: AppColors.textHi),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'glasses_all_set_tip_start_body'.tr(),
                  style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
                ),
                Text(
                  'glasses_all_set_tip_pause_body'.tr(),
                  style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
                ),
                Text(
                  'glasses_all_set_tip_end_body'.tr(),
                  style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'glasses_waitlist_access_message'.tr(),
                  style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),

          // --- Unpair ---
          BaseerPrimaryButton(
            label: 'glasses_unpair_button'.tr(),
            icon: Icons.link_off_rounded,
            tone: BaseerButtonTone.quiet,
            onPressed: _connected
                ? () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text('glasses_unpair_confirm_title'.tr()),
                        content: Text('glasses_unpair_confirm_message'.tr()),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(false),
                            child: Text('cancel'.tr()),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.of(context).pop(true),
                            child: Text('confirm'.tr()),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true || !mounted) return;
                    await getIt<PlatformBridge>().setBluetoothPreferred(false);
                    if (!mounted) return;
                    setState(() {
                      _connected = false;
                      _step1 = _StepStatus.pending;
                      _step2 = _StepStatus.pending;
                    });
                  }
                : null,
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
      ),
    );
  }

  Widget _stepCard({
    required int index,
    required String title,
    required String description,
    required _StepStatus status,
    required String buttonLabel,
    required VoidCallback? onPressed,
  }) =>
      BaseerCard(
        borderColor: status == _StepStatus.completed ? AppColors.emerald : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                BaseerIconBadge(
                  icon: _stepIcon(index),
                  color: _statusColor(status),
                  size: 48,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: AppTypography.section.copyWith(color: AppColors.textHi),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                _statusPill(status),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              description,
              style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
            ),
            const SizedBox(height: AppSpacing.md),
            BaseerPrimaryButton(
              label: status == _StepStatus.failed ? 'glasses_step_retry'.tr() : buttonLabel,
              loading: status == _StepStatus.inProgress,
              onPressed: onPressed,
            ),
          ],
        ),
      );

  IconData _stepIcon(int index) => switch (index) {
        1 => Icons.looks_one_rounded,
        2 => Icons.looks_two_rounded,
        _ => Icons.looks_3_rounded,
      };

  Color _statusColor(_StepStatus status) => switch (status) {
        _StepStatus.pending => AppColors.cyan,
        _StepStatus.inProgress => AppColors.amber,
        _StepStatus.completed => AppColors.emerald,
        _StepStatus.failed => AppColors.coral,
      };

  Widget _statusPill(_StepStatus status) => switch (status) {
        _StepStatus.pending => BaseerPill(label: 'step_pending'.tr()),
        _StepStatus.inProgress =>
          BaseerPill(label: 'step_in_progress'.tr(), color: AppColors.amber),
        _StepStatus.completed => BaseerPill(
            label: 'step_completed'.tr(),
            color: AppColors.emerald,
            icon: Icons.check_rounded,
            filled: true,
          ),
        _StepStatus.failed => BaseerPill(
            label: 'step_failed'.tr(),
            color: AppColors.coral,
            icon: Icons.error_outline_rounded,
          ),
      };
}
