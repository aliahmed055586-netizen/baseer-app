import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/models/media_models.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_graphics.dart';
import '../../../../core/services/voice_ui_service.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/app_widgets.dart';
import '../../../../data/repositories/media_repository.dart';
import '../cubit/snap_cubit.dart';
import 'narrated_video_screen.dart';

/// Snap & Scribe tab: camera, gallery (tier-limited batch), video link, and the
/// description + Ask-More surface.
class SnapScreen extends StatelessWidget {
  const SnapScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => SnapCubit(getIt<MediaRepository>(), getIt<PrefsService>())..loadPrompts(),
      child: const _SnapView(),
    );
  }
}

class _SnapView extends StatefulWidget {
  const _SnapView();

  @override
  State<_SnapView> createState() => _SnapViewState();
}

class _SnapViewState extends State<_SnapView> {
  final _question = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prefs = getIt<PrefsService>();
      if (!prefs.snapOnboardingShown && mounted) {
        await prefs.markSnapOnboarding();
        if (mounted) _showHowTo();
      }
    });
  }

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  void _showHowTo() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('snap_nscribe_info'.tr(), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.sm),
            for (var i = 1; i <= 5; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.check_circle_outline, size: 18, color: AppColors.accent),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text('snap_nscribe_$i'.tr())),
                  ],
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            AppButton(label: 'got_it'.tr(), onPressed: () => Navigator.of(context).pop()),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cubit = context.read<SnapCubit>();
    return BlocConsumer<SnapCubit, SnapState>(
      listenWhen: (a, b) => a.failure != b.failure,
      listener: (context, state) {
        if (state.failure != null) {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(SnackBar(content: Text(state.failure!.message)));
        }
      },
      builder: (context, state) => ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          SectionHeader(
            title: 'snap_nscribe'.tr(),
            subtitle: 'snap_nscribe_subtitle'.tr(),
            action: HelpAction(
              tooltip: 'how_to_use'.tr(),
              onPressed: () {
                getIt<AnalyticsService>().track(AnalyticsService.howToUseSnapClicked);
                _showHowTo();
              },
            ),
          ),
          BaseerHeroActionTile(
            title: 'camera'.tr(),
            subtitle: 'take_photo_hint'.tr(),
            icon: Icons.photo_camera_outlined,
            gradient: AppColors.brandGradient,
            speakLabel: 'التقاط صورة بالكاميرا',
            onTap: () {
              getIt<AnalyticsService>().track(AnalyticsService.cameraPhotoTaken);
              cubit.pick(fromCamera: true);
            },
          ),
          const SizedBox(height: 12),
          BaseerHeroActionTile(
            title: 'gallery'.tr(),
            subtitle: 'from_gallery'.tr(),
            icon: Icons.photo_library_outlined,
            gradient: AppColors.emeraldGradient,
            speakLabel: 'اختيار صورة من المعرض',
            onTap: () => cubit.pick(fromCamera: false),
          ),
          const SizedBox(height: 12),
          BaseerPrimaryButton(
            label: 'describe_multi'.tr(namedArgs: {'count': '${cubit.photosPerBatch}'}),
            icon: Icons.collections_outlined,
            tone: BaseerButtonTone.quiet,
            speakLabel: 'وصف عدة صور',
            onPressed: () => cubit.pick(fromCamera: false, multiple: true),
          ),
          const SizedBox(height: 12),
          BaseerHeroActionTile(
            title: 'add_video_link'.tr(),
            subtitle: 'video_link_hint'.tr(),
            icon: Icons.link,
            gradient: AppColors.hazardGradient,
            speakLabel: 'إضافة رابط فيديو',
            onTap: _promptLink,
          ),
          if (state.busy) ...[
            const SizedBox(height: AppSpacing.md),
            BaseerCard(
              borderColor: AppColors.cyan.withValues(alpha: 0.4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // A framing overlay while the image is analysed: the visual cue
                  // that Baseer is looking at what the user just captured.
                  BaseerViewfinderFrame(
                    height: 170,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 34,
                          height: 34,
                          child: CircularProgressIndicator(strokeWidth: 3),
                        ),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Semantics(
                            liveRegion: true,
                            label: state.description?.isProcessing == true
                                ? 'video_description_processing'.tr()
                                : 'image_description_processing'.tr(),
                            child: Text(
                              state.description?.isProcessing == true
                                  ? 'video_description_processing'.tr()
                                  : 'image_description_processing'.tr(),
                              textAlign: TextAlign.center,
                              style: AppTypography.label.copyWith(color: AppColors.textHi),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (state.description != null) ...[
            const SizedBox(height: AppSpacing.md),
            _descriptionCard(theme, state.description!),
          ],
          if (state.prompts.isNotEmpty && state.description == null) ...[
            const SizedBox(height: AppSpacing.md),
            SectionHeader(title: 'snap_prompts_title'.tr()),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final prompt in state.prompts)
                  ActionChip(
                    label: Text(prompt),
                    onPressed: () {
                      _question.text = prompt;
                      context.read<SnapCubit>().ask(prompt);
                    },
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// The result of a scan: what was seen, readable at a glance and speakable in
  /// one tap. Reading the result aloud is the point of the screen, so it is the
  /// primary action rather than one chip among several.
  Widget _descriptionCard(ThemeData theme, MediaDescription media) => BaseerCard(
        borderColor: AppColors.cyan.withValues(alpha: 0.4),
        glow: AppColors.cyan,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                BaseerIconBadge(
                  icon: media.kind == MediaKind.video
                      ? Icons.videocam_outlined
                      : Icons.image_outlined,
                  size: 44,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    media.title.isEmpty ? 'description'.tr() : media.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.section.copyWith(color: AppColors.textHi),
                  ),
                ),
                BaseerPill(label: media.kind.name, color: AppColors.emerald, icon: Icons.check),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: AppSpacing.cardRadius,
                border: Border.all(color: AppColors.border),
              ),
              child: Semantics(
                label: media.description,
                child: SelectableText(
                  media.description,
                  style: AppTypography.body.copyWith(
                    color: AppColors.textHi,
                    fontSize: 17,
                    height: 1.8,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            BaseerPrimaryButton(
              label: 'read_aloud'.tr(),
              icon: Icons.volume_up_outlined,
              speakLabel: 'اقرأ النتيجة بصوت عالٍ',
              onPressed: () {
                final voice = VoiceUiService.current;
                if (voice != null) {
                  voice.announce(media.description, force: true);
                } else {
                  getIt<TtsService>().speak(media.description, localeCode: 'ar');
                }
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: BaseerPrimaryButton(
                    label: 'copy_description'.tr(),
                    icon: Icons.copy,
                    tone: BaseerButtonTone.quiet,
                    speakLabel: 'نسخ الوصف',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: media.description));
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('copied_to_clipboard'.tr())));
                    },
                  ),
                ),
                if (media.hasNarration) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: BaseerPrimaryButton(
                      label: 'narrated_video_play'.tr(),
                      icon: Icons.play_arrow_rounded,
                      tone: BaseerButtonTone.quiet,
                      speakLabel: 'تشغيل الفيديو الموصوف',
                      onPressed: () {
                        getIt<AnalyticsService>()
                            .track(AnalyticsService.narratedVideoPlayClicked);
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => NarratedVideoScreen(media: media),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
            if (media.followUps.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final prompt in media.followUps)
                    ActionChip(
                      label: Text(prompt, overflow: TextOverflow.ellipsis),
                      onPressed: () => context.read<SnapCubit>().ask(prompt),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _question,
                    decoration: InputDecoration(hintText: 'ask_about_this'.tr()),
                    onSubmitted: (value) => context.read<SnapCubit>().ask(value),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Semantics(
                  button: true,
                  label: 'send'.tr(),
                  child: SizedBox(
                    width: AppSpacing.touch,
                    height: AppSpacing.touch,
                    child: Material(
                      color: AppColors.cyan,
                      borderRadius: BorderRadius.circular(AppSpacing.radius),
                      child: InkWell(
                        onTap: () {
                          final question = _question.text.trim();
                          if (question.isEmpty) return;
                          getIt<VoiceUiService>().announceControl('إرسال السؤال', role: 'زر');
                          context.read<SnapCubit>().ask(question);
                        },
                        borderRadius: BorderRadius.circular(AppSpacing.radius),
                        child: const Center(
                          child: Icon(Icons.send, color: Color(0xFF04121F), size: 26),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_isAnswering) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text('thinking'.tr()),
                ],
              ),
            ],
          ],
        ),
      );

  bool get _isAnswering => context.read<SnapCubit>().state.answering;


  Future<void> _promptLink() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('add_video_link'.tr()),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: 'video_link_hint'.tr()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('cancel'.tr()),
          ),
          FilledButton(
            onPressed: () {
              final error = Validators.url(controller.text);
              if (error != null) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(error.tr())));
                return;
              }
              Navigator.of(context).pop(controller.text.trim());
            },
            child: Text('describe'.tr()),
          ),
        ],
      ),
    );
    if (url == null || !mounted) return;
    getIt<AnalyticsService>().track(AnalyticsService.addVideoLinkClicked);
    await context.read<SnapCubit>().describeLink(url);
    if (!mounted) return;
    await context.read<SnapCubit>().pollUntilReady();
  }
}
