import '../../../../core/widgets/admin_contact.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/network/baseer_accounts.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/models/plan_model.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/widgets/accessible_control.dart';
import '../../../../data/repositories/profile_repository.dart';
import '../../../auth/presentation/cubit/session_cubit.dart';

/// Subscription screen (F11) backed by [ProfileRepository]: plan catalogue,
/// purchase (simulated in mock mode), restore, and per-tier quota summary.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});

  static const String route = '/subscribation';

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  List<PlanModel> _plans = PlanModel.catalogue;
  PlanType _selected = PlanType.premiumYearly;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (AppConfig.demo) _load();
  }

  Future<void> _load() async {
    final result = await getIt<ProfileRepository>().plans();
    result.fold((_) {}, (plans) {
      if (mounted) setState(() => _plans = plans);
    });
  }

  Future<void> _purchase() async {
    setState(() => _busy = true);
    final plan = _plans.firstWhere((p) => p.type == _selected);
    final result = await getIt<ProfileRepository>().subscribe(plan);
    if (!mounted) return;
    setState(() => _busy = false);
    result.fold(
      (failure) => ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(failure.message))),
      (user) {
        context.read<SessionCubit>().updateUser(user);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'subscribe_success'.tr(namedArgs: {'plan': plan.name}),
            ),
          ),
        );
      },
    );
  }

  Future<void> _restore() async {
    setState(() => _busy = true);
    final result = await getIt<ProfileRepository>().restorePurchases();
    if (!mounted) return;
    setState(() => _busy = false);
    result.fold(
      (failure) => ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('no_purchases_to_restore'.tr()))),
      (user) {
        context.read<SessionCubit>().updateUser(user);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('purchases_restored'.tr())));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AppConfig.accounts) return const _Usage();
    if (!AppConfig.demo)
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('live_feature_unavailable'.tr())),
      );
    final user = context.watch<SessionCubit>().state.user;
    return Scaffold(
      appBar: AppBar(title: Text('Subscriptions'.tr())),
      body: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          // --- Current plan summary ---
          BaseerCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const BaseerIconBadge(
                      icon: Icons.workspace_premium_rounded,
                      gradient: AppColors.brandGradient,
                      size: 56,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'current_plan'.tr(),
                            style: AppTypography.bodySmall.copyWith(
                              color: AppColors.textLow,
                            ),
                          ),
                          Text(
                            user?.planName ?? 'Free',
                            style: AppTypography.title.copyWith(
                              color: AppColors.textHi,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (user?.isSubscribed == true)
                      BaseerPill(
                        label: 'current_plan'.tr(),
                        color: AppColors.emerald,
                        icon: Icons.check_rounded,
                        filled: true,
                      ),
                  ],
                ),
                if (user != null) ...[
                  const SizedBox(height: AppSpacing.md),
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
                ],
                if (user?.isSubscribed == true) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'cancel_subscription_message'.tr(),
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.textLow,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),

          // --- Plan catalogue ---
          BaseerSectionHeader(
            title: 'pick_your_plan'.tr(),
            subtitle: 'important_note'.tr(),
            icon: Icons.card_membership_outlined,
          ),
          for (final plan in _plans)
            if (plan.type != PlanType.free) _planCard(plan, user?.planType),
          const SizedBox(height: AppSpacing.sm),

          // --- CTAs ---
          BaseerPrimaryButton(
            label: 'subscribe'.tr(),
            icon: Icons.workspace_premium_rounded,
            loading: _busy,
            onPressed: _purchase,
          ),
          const SizedBox(height: AppSpacing.sm),
          BaseerPrimaryButton(
            label: 'Restore Purchases'.tr(),
            icon: Icons.restore_rounded,
            tone: BaseerButtonTone.quiet,
            onPressed: _busy ? null : _restore,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'subscribe_via_store_android'.tr(),
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
          ),
          const SizedBox(height: AppSpacing.lg),
          AccessibleControl(
            label: 'about_us'.tr(),
            role: 'زر',
            onTap: () => Navigator.of(context).pushNamed('/aboutUs'),
            child: SizedBox(
              height: AppSpacing.touch,
              child: Center(
                child: Text(
                  'about_us'.tr(),
                  style: AppTypography.label.copyWith(color: AppColors.cyan),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// One plan card: emerald + pill when it is the user's current plan, cyan
  /// border while it is the selected purchase target, plain otherwise.
  Widget _planCard(PlanModel plan, PlanType? currentPlan) {
    final isCurrent = currentPlan == plan.type;
    final isSelected = _selected == plan.type;
    return BaseerCard(
      onTap: () => setState(() => _selected = plan.type),
      semanticLabel: plan.name,
      speakLabel: plan.name,
      borderColor: isCurrent
          ? AppColors.emerald
          : (isSelected ? AppColors.cyan : null),
      glow: isCurrent ? AppColors.emerald : null,
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.name,
                      style: AppTypography.section.copyWith(
                        color: AppColors.textHi,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      plan.period == 'year'
                          ? 'per_year'.tr()
                          : 'per_month'.tr(),
                      style: AppTypography.bodySmall.copyWith(
                        color: AppColors.textLow,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '\$${plan.priceLabel}',
                    style: AppTypography.title.copyWith(
                      color: AppColors.textHi,
                    ),
                  ),
                  if (isCurrent) ...[
                    const SizedBox(height: 6),
                    BaseerPill(
                      label: 'current_plan'.tr(),
                      color: AppColors.emerald,
                      icon: Icons.check_rounded,
                      filled: true,
                    ),
                  ] else if (plan.highlight != null) ...[
                    const SizedBox(height: 6),
                    BaseerPill(
                      label: plan.highlight!.tr(),
                      color: AppColors.emerald,
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _featureRow(
            'upload_100_files_per_month_short'.tr(
              namedArgs: {'count': '${plan.filesPerMonth}'},
            ),
          ),
          _featureRow(
            'describe_multi'.tr(namedArgs: {'count': '${plan.photosPerBatch}'}),
          ),
          _featureRow(
            'live_assist_hours'.tr(
              namedArgs: {'hours': '${plan.liveAssistMinutes ~/ 60}'},
            ),
          ),
          _featureRow('upload_larger_files'.tr()),
        ],
      ),
    );
  }

  Widget _featureRow(String text) => Padding(
    padding: const EdgeInsetsDirectional.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsetsDirectional.only(top: 3),
          child: Icon(
            Icons.check_circle_rounded,
            size: 18,
            color: AppColors.cyan,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
          ),
        ),
      ],
    ),
  );

  /// One read-only key/value line inside the current-plan card.
  Widget _quotaRow({
    required IconData icon,
    required String label,
    required String value,
  }) => Padding(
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
        Text(
          value,
          style: AppTypography.label.copyWith(color: AppColors.textHi),
        ),
      ],
    ),
  );
}

class _Usage extends StatefulWidget {
  const _Usage();
  @override
  State<_Usage> createState() => _UsageState();
}

class _UsageState extends State<_Usage> {
  late Future<Map<String, dynamic>> _result = getIt<BaseerAccounts>().usage();
  @override
  Widget build(BuildContext context) {
    final ar = context.locale.languageCode == 'ar';
    final titles = {
      'vision': ar
          ? 'الرؤية والمستندات والأسئلة'
          : 'Vision, documents and questions',
      'speech': ar ? 'الصوت السحابي' : 'Cloud speech',
      'live': ar ? 'بدء محادثة مباشرة' : 'Live conversation starts',
    };
    return Scaffold(
      appBar: AppBar(
        title: Text('Subscriptions'.tr()),
        actions: [
          IconButton(
            tooltip: ar ? 'تحديث' : 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() {
              _result = getIt<BaseerAccounts>().usage();
            }),
          ),
        ],
      ),
      body: SafeArea(
        child: FutureBuilder<Map<String, dynamic>>(
          future: _result,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done)
              return const Center(child: CircularProgressIndicator());
            final data = snapshot.data;
            const contact = AdminContact(messageKey: 'admin_plan_message');
            if (data == null) {
              return ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    ar
                        ? 'تعذّر تحميل الاستهلاك. اضغط تحديث.'
                        : 'Cannot load usage. Tap refresh.',
                  ),
                  const SizedBox(height: 20),
                  contact,
                ],
              );
            }
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  '${data['plan_name']}',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                if (data['end_date'] != null)
                  Text(
                    '${'end_date'.tr()}: ${data['end_date'].toString().split('T').first}',
                  ),
                const SizedBox(height: 16),
                Text('admin_plan'.tr()),
                const SizedBox(height: 12),
                contact,
                const Divider(height: 32),
                Text(
                  ar
                      ? 'طلبات من أول الشهر بتوقيت UTC'
                      : 'Requests since start of month (UTC)',
                ),
                Text('${data['period']}'),
                for (final entry in titles.entries)
                  Card(
                    child: ListTile(
                      title: Text(entry.value),
                      subtitle: Text(
                        '${data['used'][entry.key] ?? 0} ${ar ? 'من' : 'of'} ${data['limits'][entry.key]}',
                      ),
                    ),
                  ),
                Text(
                  ar
                      ? 'كل طلب بيتحسب قبل إرساله، حتى لو الخدمة فشلت. الكتاب أو الفيديو ممكن يحتاج أكتر من طلب.'
                      : 'Each request counts before dispatch, even if the provider fails. Books and videos may use several requests.',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
