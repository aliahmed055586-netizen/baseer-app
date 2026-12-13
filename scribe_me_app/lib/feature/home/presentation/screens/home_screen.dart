import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/models/document_models.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/theme/baseer_graphics.dart';
import '../../../../core/widgets/app_widgets.dart';
import '../../../auth/presentation/cubit/session_cubit.dart';
import '../cubit/scan_cubit.dart';
import 'chat_screen.dart';
import 'file_history_screen.dart';

/// Home = the assistive hub: load a document, read it aloud, jump to the reader,
/// the history or the AI chat.
///
/// The order is the order a blind user needs it: what the app is, what it can do
/// in one tap, what is loaded right now, then what was loaded before.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  static const String route = '/navBar';

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await context.read<ScanCubit>().loadRecent();
      if (!mounted) return;
      final prefs = getIt<PrefsService>();
      if (!prefs.homeOnboardingShown) {
        await prefs.markHomeOnboarding();
        getIt<AnalyticsService>().track(AnalyticsService.homeOnboardingShown);
        if (mounted) _showHowToUse();
      }
    });
  }

  void _showHowToUse() {
    // The sheet announces its own title and options: a blind user must never be
    // left guessing what just appeared on screen.
    BaseerBottomSheet.show<void>(
      context,
      title: 'home_info'.tr(),
      subtitle: 'how_to_use'.tr(),
      children: [
        for (var i = 1; i <= 7; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.check_circle_outline, size: 20, color: AppColors.emerald),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'home_info_$i'.tr(),
                    style: AppTypography.body.copyWith(color: AppColors.textMid),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        BaseerPrimaryButton(
          label: 'got_it'.tr(),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ScanCubit, ScanState>(
      listenWhen: (a, b) => a.phase != b.phase,
      listener: (context, state) {
        if (state.phase == ScanPhase.ready && state.activeFile != null) {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(SnackBar(content: Text('file_uploaded'.tr())));
          Navigator.of(context).push(
            MaterialPageRoute<String>(
              builder: (_) => ChatScreen(file: state.activeFile!),
            ),
          );
          context.read<ScanCubit>().clearActive();
        }
        if (state.phase == ScanPhase.failed && state.failure != null) {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(SnackBar(content: Text(state.failure!.message)));
        }
      },
      builder: (context, state) => RefreshIndicator(
        onRefresh: () => context.read<ScanCubit>().loadRecent(),
        child: ListView(
          padding: AppSpacing.screenPadding,
          children: [
            _heroCard(),
            const SizedBox(height: AppSpacing.md),
            BaseerSectionHeader(
              title: 'scan_file'.tr(),
              subtitle: 'smart_scan_subtitle'.tr(),
              icon: Icons.auto_awesome_outlined,
              trailing: HelpAction(
                tooltip: 'how_to_use'.tr(),
                onPressed: () {
                  getIt<AnalyticsService>().track(AnalyticsService.howToUseHomeClicked);
                  _showHowToUse();
                },
              ),
            ),
            // The two things a user actually comes here to do get hero treatment.
            BaseerHeroActionTile(
              title: 'upload_pdf'.tr(),
              subtitle: 'pdf_max_size'.tr(),
              icon: Icons.picture_as_pdf_outlined,
              gradient: AppColors.brandGradient,
              speakLabel: 'رفع ملف PDF',
              onTap: () => context.read<ScanCubit>().pickAndUpload(ScannedFileType.pdf),
            ),
            const SizedBox(height: 12),
            BaseerHeroActionTile(
              title: 'scan_image_ocr'.tr(),
              subtitle: 'from_gallery'.tr(),
              icon: Icons.document_scanner_outlined,
              gradient: AppColors.emeraldGradient,
              speakLabel: 'مسح صورة أو اختيار صورة من المعرض',
              onTap: () => context.read<ScanCubit>().captureDocumentPage(fromCamera: false),
            ),
            const SizedBox(height: AppSpacing.lg),
            // The rest stay available as compact, equally accessible tiles.
            Row(
              children: [
                Expanded(
                  child: _compactTile(
                    title: 'PowerPoint'.tr(),
                    subtitle: 'ppt_max_size'.tr(),
                    icon: Icons.slideshow_outlined,
                    color: AppColors.amber,
                    speakLabel: 'رفع عرض تقديمي',
                    onTap: () => context.read<ScanCubit>().pickAndUpload(ScannedFileType.powerpoint),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _compactTile(
                    title: 'capture_photo'.tr(),
                    subtitle: 'guided_camera'.tr(),
                    icon: Icons.photo_camera_outlined,
                    color: AppColors.cyan,
                    speakLabel: 'التقاط صورة لمستند',
                    onTap: () => context.read<ScanCubit>().captureDocumentPage(fromCamera: true),
                  ),
                ),
              ],
            ),
            if (state.extractedText.trim().isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              _readerWorkstation(state),
            ],
            if (state.uploading) ...[
              const SizedBox(height: AppSpacing.md),
              BaseerCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            state.phase == ScanPhase.processing
                                ? 'processing_file'.tr()
                                : 'uploading_media'.tr(),
                            style: AppTypography.label.copyWith(color: AppColors.textHi),
                          ),
                        ),
                        Text(
                          '${(state.progress * 100).round()}%',
                          style: AppTypography.label.copyWith(color: AppColors.cyan),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    BaseerProgressBar(value: state.progress.clamp(0, 1)),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            BaseerSectionHeader(
              title: 'file_history'.tr(),
              icon: Icons.history_rounded,
              trailing: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const FileHistoryScreen()),
                ),
                child: Text('see_all'.tr()),
              ),
            ),
            if (state.recent.isEmpty)
              BaseerEmptyState(
                icon: Icons.folder_open_outlined,
                title: 'no_files'.tr(),
                message: 'start_smart_scan_hint'.tr(),
              )
            else
              for (final file in state.recent.take(4)) _fileTile(file),
            const SizedBox(height: 12),
            _quotaCard(),
          ],
        ),
      ),
    );
  }

  /// Welcome plus what Baseer can do by voice, so the first thing a user hears on
  /// this screen is the capability list rather than a quota number.
  Widget _heroCard() => BaseerCard(
        padding: EdgeInsets.zero,
        glow: AppColors.cyan,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(AppSpacing.radius)),
              child: const WaveHeaderGraphic(height: 84),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'app_name'.tr(),
                    style: AppTypography.display.copyWith(color: AppColors.textHi),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'home_hero_subtitle'.tr(),
                    style: AppTypography.body.copyWith(color: AppColors.textMid),
                  ),
                  const SizedBox(height: 14),
                  const Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      BaseerPill(label: 'ارفع ملف', icon: Icons.upload_file_outlined),
                      BaseerPill(label: 'اقرأ المستند', icon: Icons.volume_up_outlined),
                      BaseerPill(label: 'لخّص', icon: Icons.summarize_outlined),
                      BaseerPill(label: 'اسأل أي سؤال', icon: Icons.question_answer_outlined),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _compactTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required String speakLabel,
    required VoidCallback onTap,
  }) =>
      BaseerCard(
        onTap: onTap,
        semanticLabel: '$title، $subtitle',
        speakLabel: speakLabel,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BaseerIconBadge(icon: icon, color: color, size: 44),
            const SizedBox(height: 12),
            Text(title, style: AppTypography.label.copyWith(color: AppColors.textHi)),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      );

  /// The reader workstation: progress, ergonomic playback controls, the text.
  ///
  /// Speech is the accessible channel, so reading is a first-class control here —
  /// not a menu item the user has to hunt for.
  Widget _readerWorkstation(ScanState state) {
    final pageCount = state.pageTexts.length;
    final current = pageCount == 0 ? 0 : state.pageIndex + 1;
    return BaseerCard(
      borderColor: AppColors.cyan.withValues(alpha: 0.45),
      glow: AppColors.cyan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const BaseerIconBadge(icon: Icons.menu_book_outlined, size: 44),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.activeFile?.name ?? 'extracted_text'.tr(),
                      style: AppTypography.section.copyWith(color: AppColors.textHi),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      state.reading ? 'reading_now'.tr() : 'read_aloud'.tr(),
                      style: AppTypography.bodySmall.copyWith(
                        color: state.reading ? AppColors.emerald : AppColors.textLow,
                      ),
                    ),
                  ],
                ),
              ),
              if (state.reading)
                const ListeningPulseRing(active: true, size: 34, color: AppColors.emerald),
            ],
          ),
          if (pageCount > 1) ...[
            const SizedBox(height: 18),
            BaseerProgressBar(
              value: current / pageCount,
              label: '${'page'.tr()} $current ${'of'.tr()} $pageCount',
            ),
          ],
          const SizedBox(height: 18),
          // One full-width primary action, then 56dp secondaries: a screen-reader
          // user navigates this by memory, so the shape must never move around.
          BaseerPrimaryButton(
            label: state.reading
                ? 'stop_reading'.tr()
                : (state.summaryActive ? 'read_summary'.tr() : 'read_aloud'.tr()),
            icon: state.reading ? Icons.stop_rounded : Icons.play_arrow_rounded,
            tone: state.reading ? BaseerButtonTone.danger : BaseerButtonTone.primary,
            speakLabel: state.reading ? 'إيقاف القراءة' : 'اقرأ بصوت عالٍ',
            onPressed: () {
              final scan = context.read<ScanCubit>();
              if (state.reading) {
                scan.stopReading();
              } else {
                scan.readCurrentPageAloud();
              }
            },
          ),
          const SizedBox(height: 12),
          if (pageCount > 1)
            Row(
              children: [
                Expanded(
                  child: BaseerPrimaryButton(
                    label: 'previous_page'.tr(),
                    icon: Icons.chevron_left_rounded,
                    tone: BaseerButtonTone.quiet,
                    speakLabel: 'الصفحة السابقة',
                    onPressed: () => context.read<ScanCubit>().previousPage(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: BaseerPrimaryButton(
                    label: 'next_page'.tr(),
                    icon: Icons.chevron_right_rounded,
                    tone: BaseerButtonTone.quiet,
                    speakLabel: 'الصفحة التالية',
                    onPressed: () => context.read<ScanCubit>().nextPage(),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 12),
          BaseerPrimaryButton(
            label: 'summarize_document'.tr(),
            icon: Icons.summarize_outlined,
            tone: BaseerButtonTone.quiet,
            speakLabel: 'لخّص المستند',
            onPressed: () => context.read<ScanCubit>().summarizeDocument(),
          ),
          const SizedBox(height: 18),
          // High-contrast reading surface: the brightest text on the darkest plate.
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 260),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: AppSpacing.cardRadius,
              border: Border.all(color: AppColors.border),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                state.extractedText,
                style: AppTypography.body.copyWith(
                  color: AppColors.textHi,
                  fontSize: 17,
                  height: 1.8,
                ),
              ),
            ),
          ),
          if (state.summary != null && state.summary!.trim().isNotEmpty) ...[
            const SizedBox(height: 16),
            // The summary stays on screen, not just in the ear: a low-vision user
            // reads it while it is being spoken, and a helper can point at it.
            Semantics(
              liveRegion: true,
              label: '${'summary_title'.tr()}: ${state.summary}',
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surfaceHigh,
                  borderRadius: AppSpacing.cardRadius,
                  border: Border.all(
                    color: state.summaryActive
                        ? AppColors.emerald
                        : AppColors.border,
                    width: state.summaryActive ? 2 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const BaseerIconBadge(icon: Icons.summarize_outlined, size: 34),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'summary_title'.tr(),
                            style: AppTypography.label.copyWith(color: AppColors.textHi),
                          ),
                        ),
                        BaseerPill(
                          label: state.summaryActive ? 'مفعّل' : 'محفوظ',
                          color: state.summaryActive ? AppColors.emerald : AppColors.textLow,
                          icon: state.summaryActive ? Icons.volume_up_outlined : Icons.save_outlined,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      state.summary!,
                      style: AppTypography.body.copyWith(
                        color: AppColors.textHi,
                        fontSize: 17,
                        height: 1.8,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          BaseerPrimaryButton(
            label: 'ask_ai'.tr(),
            icon: Icons.forum_outlined,
            tone: BaseerButtonTone.quiet,
            speakLabel: 'اسأل الذكاء الاصطناعي عن المستند',
            onPressed: () {
              final file = state.activeFile;
              if (file == null) return;
              Navigator.of(context).push(
                MaterialPageRoute<String>(builder: (_) => ChatScreen(file: file)),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _quotaCard() => BlocBuilder<SessionCubit, SessionState>(
        builder: (context, session) {
          final user = session.user;
          final quota = user?.plan.filesPerMonth ?? 0;
          return BaseerCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const BaseerIconBadge(icon: Icons.bolt_outlined, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'daily_quotes'.tr(),
                        style: AppTypography.label.copyWith(color: AppColors.textMid),
                      ),
                    ),
                    BaseerPill(
                      label: user?.planName ?? 'Free',
                      icon: user?.isSubscribed == true
                          ? Icons.workspace_premium
                          : Icons.person_outline,
                      color: user?.isSubscribed == true ? AppColors.emerald : AppColors.cyan,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                BaseerProgressBar(
                  value: user == null || quota == 0 ? 0 : (user.remainingFiles / quota).clamp(0, 1),
                  color: AppColors.emerald,
                  label: '${user?.remainingFiles ?? 0} ${'remaining_files'.tr()}',
                ),
              ],
            ),
          );
        },
      );

  Widget _fileTile(ScannedFile file) => BaseerCard(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<String>(builder: (_) => ChatScreen(file: file)),
        ),
        semanticLabel: '${file.name}، ${file.pages} ${'pages'.tr()}',
        speakLabel: file.name,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        margin: const EdgeInsets.only(bottom: 12),
        child: Row(
          children: [
            BaseerIconBadge(
              icon: file.isPdf ? Icons.picture_as_pdf : Icons.slideshow,
              color: file.isPdf ? AppColors.coral : AppColors.amber,
              size: 44,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.label.copyWith(color: AppColors.textHi),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${file.pages} ${'of'.tr()} ${'pages'.tr()} · ${file.sizeLabel}',
                    style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
                  ),
                ],
              ),
            ),
            BaseerPill(
              label: file.isPdf ? 'PDF' : 'PPTX',
              color: file.isPdf ? AppColors.coral : AppColors.amber,
            ),
          ],
        ),
      );
}
