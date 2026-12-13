import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/cubit/dev_mode_cubit.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/widgets/app_widgets.dart';
import '../../../../core/widgets/accessible_control.dart';

/// PIN-gated developer console (F15):
///  * switch the active data source between the local simulation, dev and prod
///  * inspect the live log ring buffer and the analytics event counters
///  * show which endpoints the current target would call
class DevConsoleScreen extends StatefulWidget {
  const DevConsoleScreen({super.key});

  static const String route = '/console';

  @override
  State<DevConsoleScreen> createState() => _DevConsoleScreenState();
}

class _DevConsoleScreenState extends State<DevConsoleScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('console'.tr()),
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: AppColors.cyan,
          labelColor: AppColors.textHi,
          unselectedLabelColor: AppColors.textLow,
          labelStyle: AppTypography.label,
          unselectedLabelStyle: AppTypography.label,
          tabs: [
            Tab(height: AppSpacing.touch, text: 'data_source_tab'.tr()),
            Tab(height: AppSpacing.touch, text: 'logs_tab'.tr()),
            Tab(height: AppSpacing.touch, text: 'analytics_tab'.tr()),
          ],
        ),
        actions: [
          AccessibleControl(
            label: 'dev_mode_disable'.tr(),
            onTap: () async {
              await context.read<DevModeCubit>().lock();
              if (context.mounted) Navigator.of(context).maybePop();
            },
            child: const SizedBox(
              width: AppSpacing.touch,
              height: AppSpacing.touch,
              child: Center(child: Icon(Icons.lock_outline)),
            ),
          ),
        ],
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _dataSourceTab(),
          _logsTab(),
          _analyticsTab(),
        ],
      ),
    );
  }

  Widget _dataSourceTab() => BlocBuilder<DevModeCubit, DevModeState>(
        builder: (context, state) => ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 24),
          children: [
            BaseerCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('dev_mode_server_title'.tr(),
                      style: AppTypography.section.copyWith(color: AppColors.textHi)),
                  const SizedBox(height: AppSpacing.xs),
                  Text('dev_mode_server_message'.tr(),
                      style: AppTypography.bodySmall.copyWith(color: AppColors.textLow)),
                  const SizedBox(height: AppSpacing.md),
                  DetailRow(
                    label: 'Active',
                    value: state.mode.name.toUpperCase(),
                    icon: Icons.router_outlined,
                  ),
                  DetailRow(
                    label: 'Base URL',
                    value: state.baseUrl,
                    icon: Icons.link,
                  ),
                  DetailRow(
                    label: 'LiveKit',
                    value: state.mode == AppMode.mock ? 'simulated engine' : state.liveKitUrl,
                    icon: Icons.settings_input_antenna,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            for (final mode in AppMode.values)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: BaseerCard(
                  onTap: () => context.read<DevModeCubit>().setMode(mode),
                  borderColor: state.mode == mode ? AppColors.cyan : null,
                  glow: state.mode == mode ? AppColors.cyan : null,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  semanticLabel: switch (mode) {
                    AppMode.mock => 'Local functional mock',
                    AppMode.dev => 'Development server',
                    AppMode.prod => 'Production',
                  },
                  child: Row(
                    children: [
                      Icon(
                        state.mode == mode ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: state.mode == mode ? AppColors.cyan : AppColors.textLow,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              switch (mode) {
                                AppMode.mock => 'Local functional mock',
                                AppMode.dev => 'Development server',
                                AppMode.prod => 'Production',
                              },
                              style: AppTypography.label.copyWith(color: AppColors.textHi),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              switch (mode) {
                                AppMode.mock =>
                                  'Simulated backend: documents, AI chat, narration, quota — no network',
                                AppMode.dev => AppConfig.devBaseUrl,
                                AppMode.prod => AppConfig.prodBaseUrl,
                              },
                              style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            Text('dev_mode_active_message'.tr(),
                style: AppTypography.bodySmall.copyWith(color: AppColors.textLow)),
          ],
        ),
      );

  Widget _logsTab() => ValueListenableBuilder<List<String>>(
        valueListenable: AppLogger.instance.notifier,
        builder: (context, lines, _) => Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${lines.length} lines',
                      style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
                    ),
                  ),
                  AccessibleControl(
                    label: 'copy_log'.tr(),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: AppLogger.instance.dump()));
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('copied_to_clipboard'.tr())));
                    },
                    child: const SizedBox(
                      width: AppSpacing.touch,
                      height: AppSpacing.touch,
                      child: Center(child: Icon(Icons.copy_all)),
                    ),
                  ),
                  AccessibleControl(
                    label: 'clear_log'.tr(),
                    onTap: AppLogger.instance.clear,
                    child: const SizedBox(
                      width: AppSpacing.touch,
                      height: AppSpacing.touch,
                      child: Center(child: Icon(Icons.delete_sweep_outlined)),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Container(
                width: double.infinity,
                margin: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: AppSpacing.cardRadius,
                  border: Border.all(color: AppColors.border),
                ),
                child: ListView.builder(
                  itemCount: lines.length,
                  itemBuilder: (context, index) {
                    final line = lines[lines.length - 1 - index];
                    return Text(
                      line,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        height: 1.5,
                        color: AppColors.textMid,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      );

  Widget _analyticsTab() {
    final analytics = getIt<AnalyticsService>();
    final counters = analytics.counters.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 24),
      children: [
        BaseerCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Analytics event counters',
                  style: AppTypography.section.copyWith(color: AppColors.textHi)),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Events the app emitted this session. Wire a real analytics SDK into '
                'AnalyticsService to ship them.',
                style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (counters.isEmpty)
          BaseerCard(
            child: Text(
              'no_events_yet'.tr(),
              style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
            ),
          )
        else
          for (final entry in counters)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: BaseerCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        entry.key,
                        style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    BaseerPill(label: '${entry.value}', color: AppColors.cyan),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// Key/value row for the data-source summary: label on the text axis, value in
/// the bold high-contrast slot, both on the Baseer type scale.
