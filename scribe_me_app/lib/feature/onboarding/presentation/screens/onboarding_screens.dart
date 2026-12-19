import '../../../../core/cubit/ui_cubits.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/services/tts_service.dart';
import '../../../profile/presentation/widgets/egyptian_voice_settings_card.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/theme/baseer_graphics.dart';
import '../../../../core/widgets/accessible_control.dart';

/// Four-step first-run flow: welcome → language → name → voice.
/// Mirrors the studied app's onboarding order, with original copy.
class OnboardingFlowScreen extends StatefulWidget {
  const OnboardingFlowScreen({super.key});

  static const String route = '/onboarding';

  @override
  State<OnboardingFlowScreen> createState() => _OnboardingFlowScreenState();
}

class _OnboardingFlowScreenState extends State<OnboardingFlowScreen> {
  final _pageController = PageController();
  final _nameController = TextEditingController();
  int _step = 0;
  String _language = getIt<PrefsService>().appLanguage;
  String _description = getIt<PrefsService>().descriptionLanguage;
  bool _speaking = false;

  static const List<Map<String, String>> _languages = [
    {'code': 'en', 'label': 'English'},
    {'code': 'ar', 'label': 'العربية'},
  ];

  @override
  void dispose() {
    _pageController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _next() {
    if (_step == 3) {
      _finish();
      return;
    }
    setState(() => _step++);
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(_step);
    } else _pageController.animateToPage(
      _step,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
    if (_step == 3) {
      getIt<AnalyticsService>().track(AnalyticsService.onboardingLanguageScreenShown);
    }
  }

  Future<void> _finish() async {
    final prefs = getIt<PrefsService>();
    await getIt<LocalizationCubit>().changeAppLanguage(_language);
    await getIt<LocalizationCubit>().changeDescriptionLanguage(_description);
    await prefs.setPreferredName(_nameController.text.trim());
    await prefs.setNarrationLanguage(_description);
    await prefs.completeOnboarding();
    getIt<AnalyticsService>().track(AnalyticsService.onboardingCompleted, {
      'language': _language,
    });
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/navBar', (r) => false);
  }

  Future<void> _previewVoice() async {
    setState(() => _speaking = true);
    await getIt<TtsService>().announce(
      'أهلًا بيك، أنا بصير. أقدر أوصف لك اللي قدامك وأقرا لك الكلام.',
      localeCode: 'ar',
    );
    if (mounted) setState(() => _speaking = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  for (var i = 0; i < 4; i++)
                    Expanded(
                      child: Container(
                        height: 4,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: i <= _step ? AppColors.cyan : AppColors.surfaceHighOf(context),
                          borderRadius: BorderRadius.circular(999),
                          boxShadow: i <= _step
                              ? AppColors.glow(AppColors.cyan, blur: 10, alpha: 0.35)
                              : null,
                        ),
                      ),
                    ),
                  const SizedBox(width: AppSpacing.sm),
                  AccessibleControl(
                    label: _step == 3 ? 'done'.tr() : 'skip'.tr(),
                    enabled: true,
                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                    onTap: _finish,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: AppSpacing.touch),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                        child: Center(
                          child: Text(
                            _step == 3 ? 'done'.tr() : 'skip'.tr(),
                            style: AppTypography.label.copyWith(
                              color: AppColors.linkOf(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _welcomeStep(),
                  _languageStep(),
                  _nameStep(),
                  _voiceStep(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BaseerPrimaryButton(
                    label: _step == 3 ? 'done'.tr() : 'next'.tr(),
                    onPressed: _step == 2 && _nameController.text.trim().isEmpty ? null : _next,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'onboarding_step_label'
                        .tr(namedArgs: {'current': '${_step + 1}', 'total': '4'}),
                    textAlign: TextAlign.center,
                    style: AppTypography.bodySmall.copyWith(color: AppColors.textLowOf(context)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _welcomeStep() => ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          const SizedBox(height: AppSpacing.md),
          const Center(child: BaseerEmblem(size: 148)),
          const SizedBox(height: AppSpacing.md),
          Text(
            'onboarding_welcome_title'.tr(),
            textAlign: TextAlign.center,
            style: AppTypography.display.copyWith(color: AppColors.textHiOf(context)),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'onboarding_welcome_body'.tr(),
            textAlign: TextAlign.center,
            style: AppTypography.body.copyWith(color: AppColors.textMidOf(context)),
          ),
          const SizedBox(height: AppSpacing.sm),
          const WaveHeaderGraphic(height: 48),
          const SizedBox(height: AppSpacing.sm),
          _bullet(Icons.description_outlined, 'onboarding_feature_scan'),
          _bullet(Icons.headphones_outlined, 'onboarding_feature_live'),
          _bullet(Icons.photo_camera_outlined, 'onboarding_feature_snap'),

        ],
      );

  Widget _languageStep() => ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'onboarding_choose_language_title'.tr(),
            style: AppTypography.title.copyWith(color: AppColors.textHiOf(context)),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'onboarding_choose_language_body'.tr(),
            style: AppTypography.body.copyWith(color: AppColors.textMidOf(context)),
          ),
          const SizedBox(height: AppSpacing.md),
          RadioGroup<String>(
            groupValue: _language,
            onChanged: (v) {
              setState(() => _language = v ?? 'en');
              context.setLocale(Locale(v ?? 'en'));
            },
            child: Column(
              children: [
                for (final language in _languages)
                  RadioListTile<String>(
                    value: language['code']!,
                    title: Text(language['label']!),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          BaseerSectionHeader(
            title: 'description_language'.tr(),
            subtitle: 'description_language_hint'.tr(),
          ),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final language in _languages)
                AccessibleControl(
                  label: language['label']!,
                  role: 'خيار',
                  selected: _description == language['code'],
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => _description = language['code']!),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: AppSpacing.touch),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: BoxDecoration(
                        color: _description == language['code']
                            ? AppColors.cyan.withValues(alpha: 0.18)
                            : AppColors.surfaceHighOf(context),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _description == language['code']
                              ? AppColors.cyan
                              : AppColors.border,
                          width: 1.4,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          language['label']!,
                          style: AppTypography.label.copyWith(
                            color: _description == language['code']
                                ? AppColors.linkOf(context)
                                : AppColors.textMidOf(context),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );

  Widget _nameStep() => ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'onboarding_your_name_title'.tr(),
            style: AppTypography.title.copyWith(color: AppColors.textHiOf(context)),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'onboarding_your_name_body'.tr(),
            style: AppTypography.body.copyWith(color: AppColors.textMidOf(context)),
          ),
          const SizedBox(height: AppSpacing.lg),
          BaseerCard(
            child: TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
              style: AppTypography.body.copyWith(color: AppColors.textHiOf(context)),
              decoration: InputDecoration(
                labelText: 'your_name'.tr(),
                prefixIcon: const Icon(Icons.person_outline),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'onboarding_name_privacy'.tr(),
            style: AppTypography.bodySmall.copyWith(color: AppColors.textLowOf(context)),
          ),
        ],
      );

  Widget _voiceStep() => ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          const EgyptianVoiceSettingsCard(),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            onPressed: _speaking ? null : _previewVoice,
            icon: const Icon(Icons.volume_up),
            label: Text('preview_voice'.tr()),
          ),
        ],
      );

  Widget _bullet(IconData icon, String key) => BaseerCard(
        margin: const EdgeInsets.only(bottom: AppSpacing.sm),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            BaseerIconBadge(icon: icon, size: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                key.tr(),
                style: AppTypography.body.copyWith(color: AppColors.textHiOf(context)),
              ),
            ),
          ],
        ),
      );
}
