import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/cubit/dev_mode_cubit.dart';
import '../../../../core/cubit/ui_cubits.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/widgets/app_widgets.dart';
import '../../../dev_console/presentation/screens/dev_console_screen.dart';
import '../../../people/presentation/screens/people_screen.dart';
import '../../../../core/services/vision_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/services/vibration_service.dart';
import '../../../../core/services/voice_ui_service.dart';
import '../../../../core/voice/global_voice_controller.dart';
import '../../../../core/widgets/accessible_control.dart';
import '../widgets/device_control_settings_card.dart';
import '../widgets/egyptian_voice_settings_card.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const String route = '/settings';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('Settings'.tr())),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          SectionHeader(title: 'Themes'.tr()),
          BlocBuilder<ThemeCubit, ThemeState>(
            builder: (context, state) => AppCard(
              child: RadioGroup<AppThemeMode>(
                groupValue: state.mode,
                onChanged: (v) =>
                    context.read<ThemeCubit>().select(v ?? AppThemeMode.system),
                child: Column(
                  children: [
                    for (final mode in AppThemeMode.values)
                      RadioListTile<AppThemeMode>(
                        value: mode,
                        title: Text(switch (mode) {
                          AppThemeMode.system => 'System'.tr(),
                          AppThemeMode.light => 'Light'.tr(),
                          AppThemeMode.dark => 'Dark'.tr(),
                        }),
                        contentPadding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SectionHeader(title: 'Language'.tr()),
          AppCard(
            child: Column(
              children: [
                BlocBuilder<LocalizationCubit, LocalizationState>(
                  builder: (context, state) => Column(
                    children: [
                      RadioGroup<String>(
                        groupValue: state.locale.languageCode,
                        onChanged: (v) async {
                          if (v == null) return;
                          await context.read<LocalizationCubit>().changeAppLanguage(v);
                          if (context.mounted) context.setLocale(Locale(v));
                        },
                        child: Column(
                          children: [
                            for (final language in const [
                              {'code': 'en', 'label': 'English'},
                              {'code': 'ar', 'label': 'العربية'},
                            ])
                              RadioListTile<String>(
                                value: language['code']!,
                                title: Text(language['label']!),
                                contentPadding: EdgeInsets.zero,
                              ),
                          ],
                        ),
                      ),
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('description_language'.tr(),
                                style: theme.textTheme.bodySmall),
                            const SizedBox(height: AppSpacing.sm),
                            Wrap(
                              spacing: AppSpacing.sm,
                              children: [
                                for (final language in AppConfig.aiLanguages)
                                  ChoiceChip(
                                    label: Text(language['label']!),
                                    selected:
                                        state.descriptionLanguage == language['code'],
                                    onSelected: (_) => context
                                        .read<LocalizationCubit>()
                                        .changeDescriptionLanguage(language['code']!),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SectionHeader(title: 'vision_provider'.tr()),
          AppCard(
            child: BlocBuilder<DevModeCubit, DevModeState>(
              builder: (context, _) => RadioGroup<VisionProviderPreference>(
                groupValue: getIt<VisionService>().preference,
                onChanged: (value) async {
                  if (value == null) return;
                  getIt<VisionService>().setPreference(value);
                  await getIt<PrefsService>().setVisionProvider(value.name);
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'vision_provider_hint'.tr(),
                      style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
                    ),
                    const SizedBox(height: 12),
                    for (final option in const [
                      (
                        VisionProviderPreference.auto,
                        'vision_provider_auto',
                        'vision_provider_auto_desc',
                        Icons.auto_mode,
                        AppColors.cyan,
                      ),
                      (
                        VisionProviderPreference.gemini,
                        'vision_provider_gemini',
                        'vision_provider_gemini_desc',
                        Icons.auto_awesome,
                        AppColors.emerald,
                      ),
                      (
                        VisionProviderPreference.nvidia,
                        'vision_provider_nvidia',
                        'vision_provider_nvidia_desc',
                        Icons.memory,
                        AppColors.amber,
                      ),
                      (
                        VisionProviderPreference.groq,
                        'vision_provider_groq',
                        'vision_provider_groq_desc',
                        Icons.bolt,
                        AppColors.cyan,
                      ),
                      (
                        VisionProviderPreference.onDevice,
                        'vision_provider_ondevice',
                        'vision_provider_ondevice_desc',
                        Icons.phone_android,
                        AppColors.textLow,
                      ),
                    ])
                      _providerCard(option.$1, option.$2, option.$3, option.$4, option.$5),
                    const SizedBox(height: 8),
                    StatefulBuilder(
                      builder: (context, setLocal) {
                        final vision = getIt<VisionService>();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'detector_sensitivity'.tr(),
                              style: AppTypography.bodySmall,
                            ),
                            Slider(
                              value: vision.objectConfidence,
                              min: 0.3,
                              max: 0.9,
                              divisions: 12,
                              label:
                                  '${(vision.objectConfidence * 100).round()}%',
                              onChanged: (value) async {
                                vision.setObjectConfidence(value);
                                await getIt<PrefsService>()
                                    .setDetectorConfidence(
                                  vision.objectConfidence,
                                );
                                setLocal(() {});
                              },
                            ),
                            Text(
                              'detector_sensitivity_desc'.tr(),
                              style: AppTypography.bodySmall
                                  .copyWith(color: AppColors.textLow),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SectionHeader(title: 'device_control_section'.tr()),
          const DeviceControlSettingsCard(),
          const SizedBox(height: AppSpacing.md),
          SectionHeader(title: 'live_assist_personalization'.tr()),
          BlocBuilder<HapticCubit, HapticState>(
            builder: (context, haptic) => Column(
              children: [
                AppCard(
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: haptic.enabled,
                    onChanged: (v) => context.read<HapticCubit>().toggle(v),
                    title: Text('enable_haptic_feedback'.tr()),
                    subtitle: Text('haptic_feedback'.tr()),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                BlocBuilder<SoundProcessingCubit, SoundProcessingState>(
                  builder: (context, sound) => AppCard(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: sound.enabled,
                      onChanged: (v) => context.read<SoundProcessingCubit>().toggle(v),
                      title: Text('processing_sound'.tr()),
                      subtitle: Text('enable_processing_sound'.tr()),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                AppCard(
                  child: StatefulBuilder(
                    builder: (context, setLocal) {
                      final prefs = getIt<PrefsService>();
                      return Column(
                        children: [
                          AccessibleSwitchTile(
                            title: 'voice_ui_guidance'.tr(),
                            subtitle: 'voice_ui_guidance_desc'.tr(),
                            value: prefs.voiceUiGuidance,
                            onChanged: (value) async {
                              await prefs.setVoiceUiGuidance(value);
                              getIt<VoiceUiService>().enabled = value;
                              // Confirm out loud even when switching it off: a
                              // silent toggle would look like a broken switch.
                              await getIt<VoiceUiService>().announce(
                                value ? 'تم تفعيل النطق التلقائي للأزرار والشاشات' : 'تم إيقاف النطق التلقائي',
                                force: true,
                              );
                              setLocal(() {});
                            },
                          ),
                          const Divider(),
                          AccessibleSwitchTile(
                            title: 'global_voice'.tr(),
                            subtitle: 'global_voice_desc'.tr(),
                            value: prefs.globalVoice,
                            onChanged: (value) async {
                              await prefs.setGlobalVoice(value);
                              final controller = getIt<GlobalVoiceController>();
                              controller.enabled = value;
                              if (value) {
                                await controller.start();
                              } else {
                                await controller.stop();
                              }
                              await getIt<VoiceUiService>().announce(
                                value ? 'تم تفعيل الاستماع الدائم' : 'تم إيقاف الاستماع الدائم',
                                force: true,
                              );
                              setLocal(() {});
                            },
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                AppCard(
                  child: StatefulBuilder(
                    builder: (context, setLocal) {
                      final vibration = getIt<VibrationService>();
                      return Column(
                        children: [
                          // Speaks its own state: a hazard alert channel a blind
                          // user cannot verify is a hazard alert they will not
                          // trust.
                          AccessibleSwitchTile(
                            title: 'vibration_alerts'.tr(),
                            subtitle: 'vibration_alerts_desc'.tr(),
                            value: vibration.alertsEnabled,
                            onChanged: (value) async {
                              vibration.alertsEnabled = value;
                              await getIt<PrefsService>().setVibrationAlerts(value);
                              setLocal(() {});
                            },
                          ),
                          const SizedBox(height: 10),
                          BaseerVibrationTest(
                            label: 'test_vibration'.tr(),
                            speakLabel: 'اختبار الاهتزاز',
                            onTest: () => vibration.testPulse(),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                EgyptianVoiceSettingsCard(),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SectionHeader(title: 'manage_profile'.tr()),
          AppCard(
            onTap: () => Navigator.of(context).pushNamed(PeopleScreen.route),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.people_outline),
              title: Text('people'.tr()),
              subtitle: Text('known_people'.tr()),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          BlocBuilder<DevModeCubit, DevModeState>(
            builder: (context, state) => AppCard(
              onTap: () => _openDevConsole(context),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.developer_mode,
                  color: state.active ? AppColors.accent : theme.hintColor,
                ),
                title: Text('dev_mode_title'.tr()),
                subtitle: Text(
                  '${state.mode.name.toUpperCase()} · ${state.baseUrl.replaceAll(RegExp(r'^mock://'), '')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          _versionTile(context),
          const SizedBox(height: AppSpacing.lg),
        ],
      ),
    );
  }

  /// One vision-engine choice, as a card rather than a bare radio row: an icon,
  /// the name, what it costs the user, and a filled marker for the active one.
  /// The `RadioListTile` stays inside so the choice keeps its radio semantics.
  Widget _providerCard(
    VisionProviderPreference value,
    String titleKey,
    String descKey,
    IconData icon,
    Color color,
  ) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppSpacing.cardRadius,
          border: Border.all(color: AppColors.border),
        ),
        child: RadioListTile<VisionProviderPreference>(
          value: value,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          secondary: BaseerIconBadge(icon: icon, color: color, size: 42),
          title: Text(
            titleKey.tr(),
            style: AppTypography.label.copyWith(color: AppColors.textHi),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              descKey.tr(),
              style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
            ),
          ),
        ),
      );

  Widget _versionTile(BuildContext context) {
    var taps = 0;
    return StatefulBuilder(
      builder: (context, setState) => AppCard(
        onTap: () async {
          taps++;
          if (taps >= 5) {
            getIt<AnalyticsService>().track(AnalyticsService.versionTapped, {'taps': taps});
            await _openDevConsole(context);
            taps = 0;
          }
          setState(() {});
        },
        child: FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, snapshot) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.info_outline),
            title: Text('version'.tr()),
            subtitle: Text(snapshot.data == null
                ? '…'
                : '${snapshot.data!.version} (${snapshot.data!.buildNumber})'),
            trailing: taps == 0 ? null : Text('$taps/5'),
          ),
        ),
      ),
    );
  }

  Future<void> _openDevConsole(BuildContext context) async {
    final cubit = context.read<DevModeCubit>();
    if (cubit.state.active) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const DevConsoleScreen()),
      );
      return;
    }
    final controller = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('dev_mode_title'.tr()),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('dev_mode_message'.tr(), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(labelText: 'dev_mode_pin_hint'.tr()),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text('confirm'.tr()),
          ),
        ],
      ),
    );
    if (pin == null || !context.mounted) return;
    if (cubit.unlock(pin)) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const DevConsoleScreen()),
      );
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('dev_mode_invalid_code'.tr())));
    }
  }
}
