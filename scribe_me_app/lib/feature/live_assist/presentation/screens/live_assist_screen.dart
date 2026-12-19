import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/voice/global_voice_controller.dart';
import '../../../../core/voice/live_assist_bridge.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/services/chime_service.dart';
import '../../../../core/services/speech_service.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/platform_bridge.dart';
import '../../../../core/services/vision_service.dart';
import '../../../../core/services/frame_grabber.dart';
import '../../../../core/services/object_search.dart';
import '../widgets/live_camera_view.dart';
import '../widgets/live_conversation.dart';
import '../../../../core/services/private_gateway.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_graphics.dart';
import '../../../../core/services/voice_ui_service.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/widgets/app_widgets.dart';
import '../../../../data/repositories/live_assist_repository.dart';
import '../cubit/live_assist_cubit.dart';
import '../../../../core/services/vibration_service.dart';

/// Live Assist: phone-camera descriptions and voice controls.
class LiveAssistScreen extends StatelessWidget {
  const LiveAssistScreen({super.key});

  static const String route = '/liveAssist';

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) {
        final cubit = LiveAssistCubit(
          getIt<LiveAssistRepository>(),
          getIt<PrefsService>(),
          getIt<PlatformBridge>(),
          getIt<TtsService>(),
          getIt<PermissionService>(),
          getIt<VisionService>(),
          getIt<FrameGrabber>(),
          getIt<ChimeService>(),
          getIt<SpeechService>(),
          getIt<VibrationService>(),
        );
        if (AppConfig.demo) cubit.loadVoices();
        // This tab lives inside the shell's IndexedStack, so the cubit is mounted
        // even while another tab is on screen — which is what lets an app-wide
        // voice command ("شغّل وضع المشي") reach it from anywhere.
        getIt<LiveAssistBridge>().attach(
          camera: (start) async {
            if (start) {
              if (cubit.state.isLive && cubit.state.narrationPaused) {
                await cubit.resumeNarration();
              } else {
                await cubit.startSession();
              }
            } else if (cubit.state.isLive || cubit.state.stage == LiveStage.preparing) {
              await cubit.endSession();
            }
          },
          walkingMode: (enabled) async {
            if (enabled && cubit.state.walkingMode && cubit.state.narrationPaused) {
              await cubit.resumeNarration();
            } else if (cubit.state.walkingMode != enabled) {
              await cubit.toggleWalkingMode();
            }
          },
          askVision: cubit.answerQuestion,
          walkingModeActive: () => cubit.state.walkingMode,
          // Spoken phrases from the app-wide recogniser land in the session's own
          // router, so barge-in, read and questions all work without a second mic.
          onSpokenText: cubit.submitSpokenQuery,
          onStopSpoken: cubit.pauseNarration,
          // Ownership persists across user mute and recogniser restart gaps.
          globalMicOwns: () => true,
          tabVisible: () {
            final controller = getIt<GlobalVoiceController>();
            return controller.tabIndex == GlobalVoiceController.liveTabIndex;
          },
          toggleGlobalListening: () async {
            final controller = getIt<GlobalVoiceController>();
            await controller.toggle();
            await getIt<PrefsService>().setGlobalVoice(controller.enabled);
            return controller.listening;
          },
        );
        return cubit;
      },
      child: const _LiveAssistView(),
    );
  }
}

class _LiveAssistView extends StatefulWidget {
  const _LiveAssistView();

  @override
  State<_LiveAssistView> createState() => _LiveAssistViewState();
}

class _LiveAssistViewState extends State<_LiveAssistView> {
  bool _introduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_introduced || !TickerMode.of(context)) return;
    _introduced = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final prefs = getIt<PrefsService>();
      if (!prefs.liveAssistOnboardingShown && mounted) {
        await prefs.markLiveAssistOnboarding();
        getIt<AnalyticsService>().track(AnalyticsService.liveAssistOnboardingShown);
        if (mounted && TickerMode.of(context) &&
            context.read<LiveAssistCubit>().state.stage == LiveStage.idle) {
          _showOnboarding();
        }
      }
    });
  }

  void _showOnboarding() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('live_assist_onboarding_title'.tr(),
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.sm),
              _row('live_assist_onboarding_go_live_body'),
              _row('camera_safety'),
              _row('live_assist_onboarding_language_body'),
              _row('live_assist_onboarding_voice_body'),
              _row('live_assist_onboarding_speed_body'),
              const SizedBox(height: AppSpacing.sm),
              Text('live_assist_onboarding_settings_note'.tr(),
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: AppSpacing.md),
              AppButton(label: 'got_it'.tr(), onPressed: () => Navigator.of(context).pop()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String key) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.check_circle_outline, size: 18, color: AppColors.accent),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(key.tr())),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BlocConsumer<LiveAssistCubit, LiveAssistState>(
      // Keep the camera, waveform and controls out of the one-second clock tick.
      buildWhen: (a,b) => a.copyWith(elapsed:b.elapsed)!=b,
      listenWhen: (a, b) => a.failure != b.failure || a.stage != b.stage,
      listener: (context, state) {
        if (state.failure != null) {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(SnackBar(content: Text(state.failure!.message)));
        }
        if (state.stage == LiveStage.ended && state.recording != null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('recording_saved_body'.tr()),
            action: SnackBarAction(label: 'ok'.tr(), onPressed: () {}),
          ));
        }
      },
      builder: (context, state) => ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          if(PrivateGateway.configured && (state.stage==LiveStage.idle || state.stage==LiveStage.ended))
            ListenableBuilder(listenable:getIt<PrivateGateway>(), builder: (context,_) =>
              getIt<PrivateGateway>().supports('gemini') ? FilledButton.icon(
                icon:const Icon(Icons.graphic_eq),label:const Text('محادثة صوتية مباشرة بدون كاميرا'),
                onPressed:()=>showDialog<void>(context:context,builder:(_)=>const LiveConversation()),
              ):const SizedBox.shrink()),
          if (state.stage != LiveStage.preparing && state.stage != LiveStage.ending) ...[
            const SizedBox(height: 12),
            _walkingModeToggle(theme, state),
            const SizedBox(height: 12),
          ],
          if (!state.walkingMode && state.stage != LiveStage.preparing && state.stage != LiveStage.ending) ...[
            Text('أسلوب الوصف', style: theme.textTheme.titleMedium),
            Wrap(spacing: 8, children: [
              for (final mode in DescriptionMode.values)
                ChoiceChip(label: Text(mode.label), selected: state.descriptionMode == mode,
                  onSelected: (_) => context.read<LiveAssistCubit>().setDescriptionMode(mode)),
            ]),
            Semantics(liveRegion: true, child: Text(switch (state.descriptionMode) {
              DescriptionMode.concise => 'وصف سريع لأهم حاجة ومكانها.',
              DescriptionMode.detailed => 'تفاصيل أكتر عن المشهد والنص الظاهر.',
              DescriptionMode.interactive => 'الوصف التلقائي متوقف. اسأل عن الصورة أو قول «كمّل» للرجوع للمختصر.',
            })),
            const SizedBox(height: 12),
          ],
          _sessionCardWithViewfinder(theme, state),
          const SizedBox(height: AppSpacing.md),
          if (state.isLive || state.stage == LiveStage.ending) _controls(theme, state),
          if (state.isLive) ...[
            const SizedBox(height: AppSpacing.md),
            _narrationFeed(theme, state),
          ],
          if (!state.isLive) ...[
            const SizedBox(height: AppSpacing.md),
            _personalization(theme, state),
            const SizedBox(height: AppSpacing.md),
            if (state.voices.isNotEmpty) _voicePicker(theme, state),
          ],
          const SizedBox(height: AppSpacing.md),
        ],
      ),
    );
  }

  Future<void> _askTarget() async {
    final cubit = context.read<LiveAssistCubit>();
    var name = '';
    final target = await showDialog<String>(context:context,builder:(dialog) =>
      StatefulBuilder(builder:(context, refresh) => AlertDialog(
        scrollable:true,
        title:Text('find_title'.tr()),
        content:Column(mainAxisSize:MainAxisSize.min, children:[
          Text('find_help'.tr()),
          TextField(autofocus:true,maxLength:48, textInputAction:TextInputAction.search,
            decoration:InputDecoration(labelText:'find_name'.tr()),
            onChanged:(value)=>refresh(()=>name=value.trim().replaceAll(RegExp(r'\s+'),' ')),
            onSubmitted:(_){if(ObjectSearch.validTarget(name)) Navigator.pop(dialog,name);}),
        ]),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialog),child:Text('cancel'.tr())),
          FilledButton(onPressed:ObjectSearch.validTarget(name) ? ()=>Navigator.pop(dialog,name) : null,
            child:Text('find_start'.tr())),
        ],
      )));
    if(mounted && target != null && cubit.state.isLive) await cubit.findObject(target);
  }

  Widget _sessionCard(ThemeData theme, LiveAssistState state) => AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    switch (state.stage) {
                      LiveStage.idle => 'live_assist_description'.tr(),
                      LiveStage.preparing => 'connecting_please_wait'.tr(),
                      LiveStage.live => state.searchTarget.isNotEmpty
                          ? 'find_active'.tr(args:[state.searchTarget])
                          : (state.beats.isNotEmpty ? 'live_assist_connected' :
                          state.notice ?? (state.narrationPaused ? 'find_paused' : 'connecting_please_wait')).tr(),
                      LiveStage.ending => 'stopping_navigation'.tr(),
                      LiveStage.ended => 'end'.tr(),
                      LiveStage.failed => 'unexpected_error_occurred'.tr(),
                    },
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                BlocSelector<LiveAssistCubit, LiveAssistState, String>(
                  selector:(value)=>value.elapsedLabel,
                  builder: (context,time)=> StatusPill(label:time,
                    icon: state.isLive ? Icons.circle : Icons.timer_outlined,
                    color: state.isLive ? AppColors.danger : null),
                ),
              ],
            ),
            if (state.isLive && !state.walkingMode) ...[
              const SizedBox(height:AppSpacing.sm),
              if (!state.narrationPaused && state.searchTarget.isEmpty &&
                  const {'live_assist_vision_nothing', 'vision_no_labels'}.contains(state.notice))
                OutlinedButton.icon(
                  onPressed: context.read<LiveAssistCubit>().retryDescription,
                  icon: const Icon(Icons.refresh_rounded), label: Text('vision_retry_now'.tr())),
              if(state.beats.isNotEmpty && state.beats.last.source == 'find' && state.narrationPaused)
                Text('find_resume'.tr()),
              SizedBox(width:double.infinity,child:OutlinedButton.icon(
                onPressed:state.searchTarget.isEmpty ? _askTarget : context.read<LiveAssistCubit>().pauseNarration,
                icon:Icon(state.searchTarget.isEmpty ? Icons.search : Icons.close),
                label:Text((state.searchTarget.isEmpty ? 'find_title' : 'find_cancel').tr()),
              )),
            ],
            if (state.degraded) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  const Icon(Icons.network_check, size: 16, color: AppColors.warning),
                  const SizedBox(width: AppSpacing.sm),
                  Text('live_assist_uplink_degraded'.tr(), style: theme.textTheme.bodySmall),
                ],
              ),
            ],
            if (state.notice != null && (!state.isLive || state.beats.isNotEmpty)) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  const Icon(Icons.info_outline, size: 16, color: AppColors.warning),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(state.notice!.tr(), style: theme.textTheme.bodySmall),
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            if (!state.isLive && state.stage != LiveStage.ending)
              BaseerPrimaryButton(
                label: 'go_live'.tr(),
                icon: Icons.play_circle_outline,
                speakLabel: 'ابدأ المساعد المباشر',
                onPressed: () {
                  getIt<AnalyticsService>().track(AnalyticsService.goLiveClicked);
                  context.read<LiveAssistCubit>().startSession();
                },
              )
            else
              BaseerPrimaryButton(
                label: 'end'.tr(),
                icon: Icons.stop_circle_outlined,
                tone: BaseerButtonTone.danger,
                speakLabel: 'إيقاف الجلسة',
                onPressed: () {
                  getIt<AnalyticsService>().track(AnalyticsService.endLiveClicked);
                  context.read<LiveAssistCubit>().endSession();
                },
              ),
          ],
        ),
      );

  /// Live sessions get the real camera as the primary viewfinder: the session
  /// card is framed by a live `CameraPreview` band so the user can see the
  /// environment the assistant is describing. The camera is owned by
  /// [LiveCameraView] and released the moment this branch leaves the tree
  /// (session ended / tab hidden / app backgrounded).
  Widget _sessionCardWithViewfinder(ThemeData theme, LiveAssistState state) {
    final live = state.isLive || state.stage == LiveStage.ending;
    if (!live) return _sessionCard(theme, state);
    final radius = BorderRadius.circular(AppSpacing.radius);
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.vertical(top: radius.topLeft),
          child: SizedBox(
            height: 300,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                LiveCameraView(
                  monitoring: state.isLive && state.walkingMode && !state.narrationPaused,
                  onScene: context.read<LiveAssistCubit>().sceneEvent,
                  onObject: context.read<LiveAssistCubit>().localObject,
                  onReady: context.read<LiveAssistCubit>().cameraReady,
                  onSuspended: context.read<LiveAssistCubit>().cameraSuspended,
                  onUnavailable: (_) => context.read<LiveAssistCubit>().cameraUnavailable(),
                ),
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.30),
                          Colors.black.withValues(alpha: 0.62),
                        ],
                      ),
                    ),
                  ),
                ),
                if(state.beats.isNotEmpty && state.beats.last.analysisMs!=null)
                  PositionedDirectional(top:10,start:12,end:12,
                    child:Align(alignment: AlignmentDirectional.centerStart,
                      child:DecoratedBox(decoration:BoxDecoration(color:Colors.black87,borderRadius:BorderRadius.circular(10)),
                        child:Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:6),
                          child:Text('${(state.beats.last.source=="onDevice" ? "vision_local_time" : "vision_analysis_time").tr()} ${state.beats.last.analysisMs} ${"vision_ms".tr()}',
                            style:AppTypography.labelSmall.copyWith(color:Colors.white))))),
                  ),
                // Live caption: the newest scene description, on frosted glass so
                // it stays readable over any camera frame. This is the line a
                // low-vision user reads while the assistant is talking.
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 10,
                  // Tapping the caption or the waveform silences the assistant at
                  // once, without waiting for the microphone to be heard.
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      final cubit = context.read<LiveAssistCubit>();
                      unawaited(state.searchTarget.isEmpty ? cubit.cancelSpeech(reason: 'caption tap') : cubit.pauseNarration());
                    },
                    child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (state.beats.isNotEmpty)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            color: AppColors.bg.withValues(alpha: 0.82),
                            child: Row(
                              children: [
                                Icon(
                                  state.narrationPaused
                                      ? Icons.pause_circle_outline
                                      : Icons.record_voice_over_outlined,
                                  size: 18,
                                  color: state.narrationPaused ? AppColors.amber : AppColors.cyan,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Semantics(
                                    excludeSemantics:true,
                                    label: state.beats.last.text,
                                    child: Text(
                                      state.beats.last.text,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.body.copyWith(
                                        color: AppColors.textHi,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      AudioWaveform(
                        bars: 22,
                        height: 26,
                        active: !state.narrationPaused,
                        amplitude: state.micOn ? 1 : 0.55,
                        color: state.narrationPaused ? AppColors.amber : AppColors.cyan,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            state.glassesVideo ? Icons.view_in_ar : Icons.videocam_outlined,
                            size: 15,
                            color: Colors.white70,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              state.glassesVideo
                                  ? 'glasses_connected'.tr()
                                  : 'live_assist_viewfinder'.tr(),
                              style: AppTypography.labelSmall.copyWith(color: Colors.white70),
                            ),
                          ),
                        ],
                      ),
                    ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ClipRRect(
          borderRadius: BorderRadius.vertical(bottom: radius.bottomLeft),
          child: _sessionCard(theme, state),
        ),
      ],
    );
  }

  /// The control deck: frosted, dark, and always in the same order, so a user who
  /// cannot see it can still find each control by position.
  Widget _controls(ThemeData theme, LiveAssistState state) => BaseerCard(
        gradient: const LinearGradient(
          colors: [AppColors.surfaceHigh, AppColors.surface],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        borderColor: AppColors.cyan,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const BaseerIconBadge(icon: Icons.settings_voice_outlined, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'live_assist_personalization'.tr(),
                    style: AppTypography.section.copyWith(color: AppColors.textHi),
                  ),
                ),
                ListeningPulseRing(
                  active: state.listening,
                  size: 32,
                  color: state.listening ? AppColors.emerald : AppColors.textLow,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _toggle(
                  theme,
                  icon: state.micOn ? Icons.mic : Icons.mic_off,
                  label: state.micOn ? 'mute'.tr() : 'unmute'.tr(),
                  active: state.micOn,
                  onTap: () {
                    getIt<AnalyticsService>().track(AnalyticsService.micToggleClicked);
                    context.read<LiveAssistCubit>().toggleMicrophone();
                  },
                ),
              ],
            ),

            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(child: _liveMicToggle(theme, state)),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: _narrationToggle(theme, state)),
              ],
            ),
          ],
        ),
      );

  /// Barge-in control: opens or closes the microphone so the user can talk over
  /// the assistant instead of waiting for it to finish.
  Widget _liveMicToggle(ThemeData theme, LiveAssistState state) => _compactToggle(
        theme,
        active: state.listening,
        icon: state.listening ? Icons.hearing : Icons.hearing_disabled,
        label: (state.listening ? 'mic_open' : 'mic_closed').tr(),
        semanticsLabel: 'barge_in_semantics'.tr(),
        onTap: () => context.read<LiveAssistCubit>().toggleListening(),
      );

  /// Pause/resume automatic narration — the on-screen twin of saying "توقف".
  Widget _narrationToggle(ThemeData theme, LiveAssistState state) => _compactToggle(
        theme,
        active: state.narrationPaused,
        icon: state.narrationPaused ? Icons.play_arrow : Icons.pause,
        label: (state.narrationPaused ? 'resume_narration' : 'pause_narration').tr(),
        semanticsLabel: 'narration_semantics'.tr(),
        onTap: () => context.read<LiveAssistCubit>().toggleNarrationPaused(),
      );

  Widget _compactToggle(
    ThemeData theme, {
    required bool active,
    required IconData icon,
    required String label,
    required String semanticsLabel,
    required VoidCallback onTap,
  }) {
    final foreground = active ? const Color(0xFF04121F) : AppColors.textMid;
    return Semantics(
      container:true,excludeSemantics:true,onTap:onTap,
      toggled: active,
      label: semanticsLabel,
      child: InkWell(
        onTap: () {
          getIt<VoiceUiService>().announceControl(label, role: 'زر');
          onTap();
        },
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          constraints: const BoxConstraints(minHeight: AppSpacing.touch),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: active ? AppColors.emerald : AppColors.surfaceHigh,
            borderRadius: BorderRadius.circular(AppSpacing.radius),
            border: Border.all(color: active ? AppColors.emerald : AppColors.border),
            boxShadow: active ? AppColors.glow(AppColors.emerald, blur: 18) : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: foreground),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(color: foreground),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Prominent Walking & Navigation Mode switch.
  ///
  /// Its own full-width control rather than a fifth icon: it changes what the
  /// assistant says and how often, and the person toggling it is usually not
  /// looking at the screen — so it gets a TalkBack label + toggled state, a large
  /// touch target, an unmistakable visual state, and spoken confirmation.
  /// Walking & Hazard Mode: the one control here that is a safety feature, so it
  /// gets hero treatment — a sonar sweep, an accent that shifts from grey to
  /// emerald, and a border that thickens when armed. Colour is never the only
  /// signal: the pulse animates and the check mark fills.
  Widget _walkingModeToggle(ThemeData theme, LiveAssistState state) {
    final paused = state.walkingMode && state.narrationPaused;
    final active = state.isLive && state.walkingMode && !paused;
    final status = paused ? 'walk_paused' :
        state.notice == 'walking_unavailable' ? 'walking_unavailable' :
        !active ? 'walking_mode_off' : state.notice ??
        (state.beats.isEmpty ? 'walk_starting' : 'walking_mode_on');
    void activate() {
      final cubit = context.read<LiveAssistCubit>();
      if (paused) {
        cubit.resumeNarration();
      } else {
        cubit.toggleWalkingMode();
      }
    }
    return Semantics(
      container:true,excludeSemantics:true,
      onTap: activate,
      value: status.tr(),
      toggled: active,
      label: 'walking_mode_semantics'.tr(),
      hint: 'walking_mode_hint'.tr(),
      child: InkWell(
        onTap: () {
          getIt<AnalyticsService>().track(AnalyticsService.walkingModeToggled);
          activate();
        },
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            gradient: active && state.notice == null ? AppColors.emeraldGradient : null,
            color: active ? (state.notice == null ? null : AppColors.amber) : AppColors.surfaceHigh,
            borderRadius: BorderRadius.circular(AppSpacing.radius),
            border: Border.all(
              color: active ? AppColors.emerald : AppColors.border,
              width: active ? 2 : 1,
            ),
            boxShadow: active ? AppColors.glow(AppColors.emerald, blur: 26) : null,
          ),
          child: Row(
            children: [
              SonarRadarPulse(
                active: active,
                size: 62,
                color: active ? const Color(0xFF04160F) : AppColors.textLow,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'walking_mode'.tr(),
                      style: AppTypography.section.copyWith(
                        color: active ? const Color(0xFF04160F) : AppColors.textHi,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      status.tr(),
                      style: AppTypography.bodySmall.copyWith(
                        color: active ? const Color(0xFF04160F) : AppColors.textLow,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                active ? (state.notice != null ? Icons.info_outline : Icons.sensors) : Icons.play_circle_outline,
                size: 28,
                color: active ? const Color(0xFF04160F) : AppColors.textLow,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toggle(
    ThemeData theme, {
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) =>
      Semantics(
        container:true,excludeSemantics:true,onTap:onTap,
        toggled: active,
        label: label,
        child: InkWell(
          onTap: () {
            getIt<VoiceUiService>().announceControl(label, role: 'زر');
            onTap();
          },
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          child: Container(
            constraints: const BoxConstraints(
              minWidth: AppSpacing.touch,
              minHeight: AppSpacing.touch,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 26, color: active ? AppColors.cyan : AppColors.textLow),
                const SizedBox(height: 6),
                Text(
                  label,
                  style: AppTypography.labelSmall.copyWith(
                    color: active ? AppColors.textHi : AppColors.textLow,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  /// What the assistant is saying, as a high-contrast live caption: the newest
  /// line large enough to read at arm's length, history underneath it.
  Widget _narrationFeed(ThemeData theme, LiveAssistState state) => BaseerCard(
        borderColor: AppColors.cyan.withValues(alpha: 0.35),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BaseerSectionHeader(
              title: 'live_assist_description'.tr(),
              icon: Icons.graphic_eq,
              subtitle: 'camera_safety'.tr(),
              trailing: state.narrationPaused
                  ? const BaseerPill(label: 'متوقف', color: AppColors.amber, icon: Icons.pause)
                  : state.beats.isEmpty ? null : const BaseerPill(label: 'مباشر', color: AppColors.emerald, icon: Icons.circle),
            ),
            if (state.beats.isEmpty)
              Text(
                (state.notice ?? 'connecting_please_wait').tr(),
                style: AppTypography.body.copyWith(color: AppColors.textLowOf(context)),
              )
            else ...[
              Semantics(
                container:true,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.bgOf(context),
                    borderRadius: AppSpacing.cardRadius,
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    state.beats.last.text,
                    style: AppTypography.body.copyWith(
                      color: AppColors.textHiOf(context),
                      fontSize: 18,
                      height: 1.7,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              for (final beat in state.beats.reversed.skip(1).take(5))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        beat.priority ? Icons.priority_high : Icons.volume_up_outlined,
                        size: 17,
                        color: beat.priority ? AppColors.amber : AppColors.textLowOf(context),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          beat.text,
                          style: AppTypography.bodySmall.copyWith(
                            color: beat.priority ? AppColors.textHiOf(context) : AppColors.textMidOf(context),
                            fontWeight: beat.priority ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      );

  Widget _personalization(ThemeData theme, LiveAssistState state) => BaseerCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BaseerSectionHeader(
              title: 'live_assist_personalization'.tr(),
              icon: Icons.tune,
              subtitle: 'personalization_next_session_note'.tr(),
            ),
            Text('personality'.tr(), style: theme.textTheme.bodySmall),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final personality in AppConfig.personalities)
                  ChoiceChip(
                    label: Text('personality_$personality'.tr()),
                    selected: state.personality == personality,
                    onSelected: (_) => context.read<LiveAssistCubit>().setPersonality(personality),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text('Response Speed'.tr(), style: theme.textTheme.bodySmall),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final speed in AppConfig.responseSpeeds)
                  ChoiceChip(
                    label: Text(switch (speed) {
                      'fast' => 'Fast'.tr(),
                      'very_fast' => 'Very Fast'.tr(),
                      _ => 'Default'.tr(),
                    }),
                    selected: state.speed == speed,
                    onSelected: (_) => context.read<LiveAssistCubit>().setSpeed(speed),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text('app_language'.tr(), style: theme.textTheme.bodySmall),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final language in AppConfig.aiLanguages)
                  ChoiceChip(
                    label: Text(language['label']!),
                    selected: state.language == language['code'],
                    onSelected: (_) =>
                        context.read<LiveAssistCubit>().setLanguage(language['code']!),
                  ),
              ],
            ),
          ],
        ),
      );

  Widget _voicePicker(ThemeData theme, LiveAssistState state) => BaseerCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BaseerSectionHeader(
              title: 'ai_voice_title'.tr(),
              icon: Icons.record_voice_over_outlined,
            ),
            if (state.voices.isEmpty)
              Text('loading_please_wait'.tr(), style: theme.textTheme.bodySmall),
            for (final voice in state.voices)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  state.selectedVoiceId == voice.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: theme.colorScheme.primary,
                ),
                title: Text(voice.name),
                subtitle: Text('${voice.gender} · ${voice.language.toUpperCase()}'),
                onTap: () => context.read<LiveAssistCubit>().selectVoice(voice.id),
              ),
          ],
        ),
      );
}
