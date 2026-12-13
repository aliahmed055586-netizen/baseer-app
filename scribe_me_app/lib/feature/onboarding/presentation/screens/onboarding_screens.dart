import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/services/tts_service.dart';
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
  String _language = 'en';
  String _voiceId = 'v_aria';
  bool _speaking = false;

  static const List<Map<String, String>> _languages = [
    {'code': 'en', 'label': 'English'},
    {'code': 'ar', 'label': 'العربية'},
    {'code': 'fr', 'label': 'Français'},
    {'code': 'es', 'label': 'Español'},
  ];

  static const List<Map<String, String>> _voices = [
    {'id': 'v_aria', 'label': 'Aria', 'desc': 'Calm, clear, neutral accent'},
    {'id': 'v_omar', 'label': 'Omar', 'desc': 'Warm, low pitch, Arabic' },
    {'id': 'v_noor', 'label': 'Noor', 'desc': 'Bright, friendly, Arabic' },
    {'id': 'v_luca', 'label': 'Luca', 'desc': 'Measured, precise, Italian accent' },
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
    _pageController.animateToPage(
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
    await prefs.setAppLanguage(_language);
    await prefs.setPreferredName(_nameController.text.trim());
    await prefs.setVoiceId(_voiceId);
    await prefs.completeOnboarding();
    getIt<AnalyticsService>().track(AnalyticsService.onboardingCompleted, {
      'language': _language,
      'voice': _voiceId,
    });
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/navBar', (r) => false);
  }

  Future<void> _previewVoice(String voiceId) async {
    setState(() => _speaking = true);
    final tts = getIt<TtsService>();
    await tts.speak(
      'Hello, I am your reading assistant. I will describe what is in front of you and '
      'answer your questions.',
      localeCode: _language,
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
                          color: i <= _step ? AppColors.cyan : AppColors.surfaceHigh,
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
                    enabled: _step == 3,
                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                    onTap: _step == 3 ? _finish : null,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: AppSpacing.touch),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                        child: Center(
                          child: Text(
                            _step == 3 ? 'done'.tr() : 'skip'.tr(),
                            style: AppTypography.label.copyWith(
                              color: _step == 3 ? AppColors.cyan : AppColors.textLow,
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
                    style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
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
            style: AppTypography.display.copyWith(color: AppColors.textHi),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'onboarding_welcome_body'.tr(),
            textAlign: TextAlign.center,
            style: AppTypography.body.copyWith(color: AppColors.textMid),
          ),
          const SizedBox(height: AppSpacing.sm),
          const WaveHeaderGraphic(height: 48),
          const SizedBox(height: AppSpacing.sm),
          _bullet(Icons.description_outlined, 'onboarding_feature_scan'),
          _bullet(Icons.headphones_outlined, 'onboarding_feature_live'),
          _bullet(Icons.photo_camera_outlined, 'onboarding_feature_snap'),
          _bullet(Icons.people_outline, 'onboarding_feature_people'),
        ],
      );

  Widget _languageStep() => ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'onboarding_choose_language_title'.tr(),
            style: AppTypography.title.copyWith(color: AppColors.textHi),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'onboarding_choose_language_body'.tr(),
            style: AppTypography.body.copyWith(color: AppColors.textMid),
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
              for (final language in AppConfig.aiLanguages.take(4))
                AccessibleControl(
                  label: language['label']!,
                  role: 'خيار',
                  selected: _language == language['code'],
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => _language = language['code']!),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: AppSpacing.touch),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: BoxDecoration(
                        color: _language == language['code']
                            ? AppColors.cyan.withValues(alpha: 0.18)
                            : AppColors.surfaceHigh,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _language == language['code']
                              ? AppColors.cyan
                              : AppColors.border,
                          width: 1.4,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          language['label']!,
                          style: AppTypography.label.copyWith(
                            color: _language == language['code']
                                ? AppColors.cyan
                                : AppColors.textMid,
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
            style: AppTypography.title.copyWith(color: AppColors.textHi),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'onboarding_your_name_body'.tr(),
            style: AppTypography.body.copyWith(color: AppColors.textMid),
          ),
          const SizedBox(height: AppSpacing.lg),
          BaseerCard(
            child: TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
              style: AppTypography.body.copyWith(color: AppColors.textHi),
              decoration: InputDecoration(
                labelText: 'your_name'.tr(),
                prefixIcon: const Icon(Icons.person_outline),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'onboarding_name_privacy'.tr(),
            style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
          ),
        ],
      );

  Widget _voiceStep() => ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'onboarding_choose_voice_title'.tr(),
            style: AppTypography.title.copyWith(color: AppColors.textHi),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'onboarding_choose_voice_body'.tr(),
            style: AppTypography.body.copyWith(color: AppColors.textMid),
          ),
          const SizedBox(height: AppSpacing.md),
          for (final voice in _voices)
            BaseerCard(
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              onTap: () => setState(() => _voiceId = voice['id']!),
              borderColor: _voiceId == voice['id'] ? AppColors.emerald : AppColors.border,
              glow: _voiceId == voice['id'] ? AppColors.emerald : null,
              semanticLabel: '${voice['label']}، ${voice['desc']}',
              speakLabel: '${voice['label']}، ${voice['desc']}',
              child: Row(
                children: [
                  Icon(
                    _voiceId == voice['id']
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: _voiceId == voice['id'] ? AppColors.emerald : AppColors.textLow,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          voice['label']!,
                          style: AppTypography.section.copyWith(color: AppColors.textHi),
                        ),
                        Text(
                          voice['desc']!,
                          style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
                        ),
                      ],
                    ),
                  ),
                  AccessibleControl(
                    label: 'preview_voice'.tr(),
                    enabled: !_speaking,
                    borderRadius: BorderRadius.circular(999),
                    onTap: _speaking ? null : () => _previewVoice(voice['id']!),
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: Icon(
                        _speaking ? Icons.volume_up : Icons.play_circle_outline,
                        color: _speaking ? AppColors.amber : AppColors.cyan,
                        size: 28,
                      ),
                    ),
                  ),
                ],
              ),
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
                style: AppTypography.body.copyWith(color: AppColors.textHi),
              ),
            ),
          ],
        ),
      );
}
