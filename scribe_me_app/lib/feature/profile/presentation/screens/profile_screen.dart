import 'package:easy_localization/easy_localization.dart';
import 'dart:ui' as ui;
import '../../../../core/config/app_config.dart';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/models/plan_model.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/accessible_control.dart';
import '../../../../core/widgets/app_widgets.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../../../../data/repositories/profile_repository.dart';
import '../../../auth/presentation/cubit/session_cubit.dart';
import '../../../../feature/dev_console/presentation/screens/dev_console_screen.dart';
import '../../../../feature/live_assist/presentation/screens/glasses_setup_screen.dart';
import '../../../../feature/people/presentation/screens/people_screen.dart';
import '../../../../feature/profile/presentation/screens/subscription_screen.dart';
import '../../../../feature/support/presentation/screens/support_screens.dart';
import '../../presentation/screens/settings_screen.dart';

/// Profile tab: identity, plan/quota, personalisation summary and the entry
/// points to every secondary surface (people, glasses, settings, support).
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  static const String route = '/profile';

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SessionCubit, SessionState>(
      builder: (context, session) {
        final user = session.user;
        if (user == null) {
          return Center(child: BaseerPrimaryButton(
            label: 'Settings'.tr(),
            onPressed: () => Navigator.of(context).pushNamed(SettingsScreen.route),
          ));
        }
        return RefreshIndicator(
          onRefresh: () => context.read<SessionCubit>().refreshProfile(),
          child: ListView(
            padding: AppSpacing.screenPadding,
            children: [
              // --- Identity header ---
              BaseerCard(
                child: Row(
                  children: [
                    const BaseerIconBadge(
                      icon: Icons.person_rounded,
                      gradient: AppColors.brandGradient,
                      size: 60,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user.name.isEmpty ? user.username : user.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.section.copyWith(color: AppColors.textHiOf(context)),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            user.email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodySmall.copyWith(color: AppColors.textLowOf(context)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    if (MediaQuery.textScalerOf(context).scale(16)<=20 && MediaQuery.sizeOf(context).width>=360) BaseerPill(
                      label: user.planName,
                      icon: user.isSubscribed ? Icons.workspace_premium : Icons.person_outline,
                      color: user.isSubscribed ? AppColors.emerald : AppColors.cyan,
                      filled: user.isSubscribed,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // --- Plan + quota group ---
              BaseerSectionHeader(
                title: 'Subscriptions'.tr(),
                subtitle: AppConfig.accounts ? user.planName : user.isSubscribed ? 'active_subscription'.tr() : 'upgrade'.tr(),
                icon: Icons.workspace_premium_outlined,
              ),
              BaseerCard(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(settings: const RouteSettings(name:SubscriptionScreen.route),builder: (_) => const SubscriptionScreen()),
                ),
                semanticLabel: AppConfig.accounts ? null : 'Subscriptions'.tr(),
                speakLabel: 'Subscriptions'.tr(),
                child: AppConfig.accounts ? ListTile(leading:const Icon(Icons.pie_chart_outline),title:Text(context.locale.languageCode=='ar'?'استهلاك الشهر':'Monthly usage'),trailing:const Icon(Icons.chevron_right)) : Column(
                  children: [
                    _quotaRow(
                      icon: Icons.description_outlined,
                      label: 'remaining_files'.tr(),
                      value: '${user.remainingFiles}',
                    ),
                    _quotaRow(
                      icon: Icons.timer_outlined,
                      label: 'Remaining Hours'.tr(),
                      value: user.remainingLiveTimeFormatted,
                    ),
                    _quotaRow(
                      icon: Icons.people_outline,
                      label: 'known_people'.tr(),
                      value: '${user.knownPeopleCount}/${user.knownPeopleLimit}',
                    ),
                    if (user.planEndDate != null)
                      _quotaRow(
                        icon: Icons.event_outlined,
                        label: 'end_date'.tr(),
                        value: Formatters.relative(user.planEndDate),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // --- Manage profile group ---
              BaseerSectionHeader(
                title: 'manage_profile'.tr(),
                icon: Icons.manage_accounts_outlined,
              ),
              if(!AppConfig.accounts) _tile(
                context,
                icon: Icons.people_outline,
                title: 'people'.tr(),
                subtitle: 'known_people'.tr(),
                route: PeopleScreen.route,
              ),
              _tile(
                context,
                icon: Icons.view_in_ar_outlined,
                title: 'glasses'.tr(),
                subtitle: 'glasses_setup_title'.tr(),
                route: GlassesSetupScreen.route,
              ),
              _tile(
                context,
                icon: Icons.settings_outlined,
                title: 'Settings'.tr(),
                subtitle: 'app_language'.tr(),
                route: SettingsScreen.route,
              ),
              _tile(
                context,
                icon: Icons.badge_outlined,
                title: 'Change UserName'.tr(),
                subtitle: user.username,
                onTap: () => _changeUsername(context, user.username),
              ),
              _tile(
                context,
                icon: Icons.lock_outline,
                title: 'Change Password'.tr(),
                subtitle: 'password_requirements'.tr(),
                onTap: () => _changePassword(context),
              ),
              _tile(
                context,
                icon: Icons.support_agent_outlined,
                title: 'Contact us'.tr(),
                subtitle: 'admin_whatsapp'.tr(),
                route: ContactUsScreen.route,
              ),
              _tile(
                context,
                icon: Icons.info_outline,
                title: 'about_us'.tr(),
                subtitle: 'version'.tr(),
                route: AboutUsScreen.route,
              ),
              _tile(
                context,
                icon: Icons.share_outlined,
                title: 'Share with friends'.tr(),
                subtitle: 'share_app_message'.tr(),
                onTap: () => getIt<AnalyticsService>().track(AnalyticsService.instagramLinkClicked),
              ),
              const SizedBox(height: AppSpacing.md),

              // --- Session actions ---
              BaseerPrimaryButton(
                label: 'LogOut'.tr(),
                icon: Icons.logout_rounded,
                tone: BaseerButtonTone.quiet,
                onPressed: () async {
                  getIt<AnalyticsService>().track(AnalyticsService.logoutClicked);
                  await context.read<SessionCubit>().logout();
                  if (context.mounted) {
                    Navigator.of(context).pushNamedAndRemoveUntil('/login', (r) => false);
                  }
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              if(AppConfig.demo) AccessibleControl(
                label: 'Delete Account'.tr(),
                role: 'زر',
                onTap: () => _confirmDeleteAccount(context),
                child: SizedBox(
                  height: AppSpacing.touch,
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.coral),
                        const SizedBox(width: AppSpacing.sm),
                        Text(
                          'Delete Account'.tr(),
                          style: AppTypography.label.copyWith(color: AppColors.coral),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
          ),
        );
      },
    );
  }

  /// One read-only key/value line inside the plan summary card.
  Widget _quotaRow({
    required IconData icon,
    required String label,
    required String value,
  }) =>
      Padding(
        padding: const EdgeInsetsDirectional.symmetric(vertical: 6),
        child: Row(
          children: [
            BaseerIconBadge(icon: icon, size: 38),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(value, style: AppTypography.label.copyWith(color: AppColors.textHi)),
          ],
        ),
      );

  Widget _tile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    String? route,
    VoidCallback? onTap,
  }) {
    final action = onTap ??
        (route == null
            ? null
            : () {
                getIt<AnalyticsService>().track(AnalyticsService.manageProfileClicked);
                Navigator.of(context).pushNamed(route);
              });
    return BaseerSettingsRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      onTap: action,
      trailing: action == null
          ? null
          : Icon(
              Directionality.of(context) == ui.TextDirection.rtl
                  ? Icons.chevron_left_rounded
                  : Icons.chevron_right_rounded,
              size: 24,
              color: AppColors.textLow,
            ),
    );
  }

  Future<void> _changeUsername(BuildContext context, String current) async {
    final controller = TextEditingController(text: current);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Change UserName'.tr()),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(labelText: 'username'.tr()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text('save_changes'.tr()),
          ),
        ],
      ),
    );
    if (value == null || value.isEmpty || !context.mounted) return;
    final session = context.read<SessionCubit>();
    final result = await getIt<ProfileRepository>().update(username: value);
    result.fold(
      (failure) => ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failure.message))),
      session.updateUser,
    );
  }

  Future<void> _changePassword(BuildContext context) async {
    final current = TextEditingController();
    final next = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Change Password'.tr()),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: current,
                obscureText: true,
                decoration: InputDecoration(labelText: 'current_password'.tr()),
                validator: (v) => (v ?? '').isEmpty ? 'password_empty'.tr() : null,
              ),
              const SizedBox(height: AppSpacing.sm),
              TextFormField(
                controller: next,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'new_password'.tr(),
                  helperText: 'password_requirements'.tr(),
                ),
                validator: (v) =>
                    (v ?? '').length < 8 ? 'password_min_length'.tr() : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('cancel'.tr()),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() == true) {
                Navigator.of(context).pop(true);
              }
            },
            child: Text('confirm'.tr()),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    getIt<AnalyticsService>().track(AnalyticsService.changePasswordClicked);
    final result = await getIt<AuthRepository>().changePassword(
      currentPassword: current.text,
      newPassword: next.text,
    );
    if (!context.mounted) return;
    result.fold(
      (failure) => ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failure.message))),
      (_) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('password_changed_success'.tr())),
      ),
    );
  }

  Future<void> _confirmDeleteAccount(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Are you sure?'.tr()),
        content: Text('This action will permanently delete your account.'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Delete'.tr()),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    getIt<AnalyticsService>().track(AnalyticsService.deleteAccountClicked);
    await context.read<SessionCubit>().logout();
    if (context.mounted) {
      Navigator.of(context).pushNamedAndRemoveUntil('/login', (r) => false);
    }
  }
}

/// The dev console is reachable from Settings; keep the import anchored here so
/// tree-shaking stays honest in release builds.
const Type devConsoleAnchor = DevConsoleScreen;
const Type planAnchor = PlanType;
