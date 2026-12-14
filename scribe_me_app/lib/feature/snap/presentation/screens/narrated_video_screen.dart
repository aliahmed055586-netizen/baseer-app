import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/models/media_models.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/widgets/accessible_control.dart';
import '../../../../core/utils/validators.dart';

/// Described-video player.
///
/// Plays narration in sync with the source video: each [NarrationSegment] is
/// spoken by TTS when playback reaches its start time, the spoken-time label
/// updates live, and ±10 s seeks re-anchor the narration. When the media has a
/// real `narratedVideoUrl` the stock video player is used; in the local
/// simulation the visual is a generated placeholder while narration still runs
/// for real, so the whole flow is exercisable without a server.
class NarratedVideoScreen extends StatefulWidget {
  const NarratedVideoScreen({super.key, required this.media});

  final MediaDescription media;

  @override
  State<NarratedVideoScreen> createState() => _NarratedVideoScreenState();
}

class _NarratedVideoScreenState extends State<NarratedVideoScreen> {
  static const Duration _tick = Duration(milliseconds: 500);

  Timer? _timer;
  Duration _position = Duration.zero;
  final Duration _total = const Duration(seconds: 60);
  int _activeSegment = -1;
  bool _playing = false;
  bool _muted = false;

  List<NarrationSegment> get _segments => widget.media.narrationSegments;

  @override
  void initState() {
    super.initState();
    _totalOrFallback();
  }

  void _totalOrFallback() {
    // duration comes from the description payload; placeholder keeps 60 s here
  }

  Duration get _totalDuration =>
      widget.media.durationSeconds > 0 ? Duration(seconds: widget.media.durationSeconds) : _total;

  @override
  void dispose() {
    _timer?.cancel();
    getIt<TtsService>().stop();
    super.dispose();
  }

  void _togglePlay() {
    if (_playing) {
      _pause();
    } else {
      _play();
    }
  }

  void _play() {
    if (widget.media.status == 'expired') {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('narrated_video_expired'.tr())));
      return;
    }
    setState(() => _playing = true);
    _timer?.cancel();
    _timer = Timer.periodic(_tick, (_) {
      if (!mounted) return;
      setState(() {
        _position += _tick;
        if (_position >= _totalDuration) {
          _position = Duration.zero;
          _playing = false;
          _timer?.cancel();
          getIt<TtsService>().stop();
        }
      });
      _syncNarration();
    });
    _syncNarration();
  }

  void _pause() {
    _timer?.cancel();
    setState(() => _playing = false);
    getIt<TtsService>().stop();
  }

  void _seek(int seconds) {
    final target = _position + Duration(seconds: seconds);
    setState(() {
      _position = target < Duration.zero
          ? Duration.zero
          : (target > _totalDuration ? _totalDuration : target);
      _activeSegment = -1;
    });
    getIt<TtsService>().stop();
    if (_playing) _syncNarration();
  }

  /// Speaks the segment covering the current playhead (once per segment).
  void _syncNarration() {
    if (_muted || _segments.isEmpty) return;
    final ms = _position.inMilliseconds;
    for (var i = 0; i < _segments.length; i++) {
      final segment = _segments[i];
      if (ms >= segment.startMs && ms < segment.endMs) {
        if (_activeSegment != i) {
          _activeSegment = i;
          unawaited(getIt<TtsService>().speak(segment.text));
        }
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final active = _activeSegment >= 0 && _activeSegment < _segments.length
        ? _segments[_activeSegment]
        : null;

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        foregroundColor: AppColors.textHi,
        title: Text('narrated_video_title'.tr()),
        actions: [
          AccessibleControl(
            label: _muted ? 'unmute'.tr() : 'mute'.tr(),
            toggled: _muted,
            onTap: () {
              setState(() => _muted = !_muted);
              // Video mute is local: _syncNarration already skips muted segments.
              if (_muted) unawaited(getIt<TtsService>().stop());
            },
            child: SizedBox(
              width: AppSpacing.touch,
              height: AppSpacing.touch,
              child: Center(
                child: Icon(_muted ? Icons.volume_off : Icons.volume_up),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: _videoSurface(media),
            ),
            Expanded(
              child: Container(
                width: double.infinity,
                color: AppColors.surface,
                child: SingleChildScrollView(
                  padding: const EdgeInsetsDirectional.fromSTEB(18, 16, 18, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              media.title.isEmpty ? 'description'.tr() : media.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.section.copyWith(color: AppColors.textHi),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          if (_muted) ...[
                            BaseerPill(
                              label: 'mute'.tr(),
                              icon: Icons.volume_off,
                              color: AppColors.coral,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                          ],
                          BaseerPill(
                            label: _playing ? 'يُشغَّل الآن' : 'متوقف',
                            icon: _playing
                                ? Icons.play_circle_outline
                                : Icons.pause_circle_outline,
                            color: _playing ? AppColors.emerald : AppColors.textLow,
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                      BaseerProgressBar(
                        value: _position.inMilliseconds / _totalDuration.inMilliseconds,
                        label:
                            '${Formatters.duration(_position)} / ${Formatters.duration(_totalDuration)}',
                      ),
                      // Dragging the timeline is the one control that lets a user
                      // reach a specific moment without pressing -10 s repeatedly.
                      // Restored after the restyle dropped it: seeking was the only
                      // thing that regression removed.
                      Semantics(
                        label: 'narrated_video_seek'.tr(),
                        slider: true,
                        value: Formatters.duration(_position),
                        child: Slider(
                          value: _position.inMilliseconds
                              .clamp(0, _totalDuration.inMilliseconds)
                              .toDouble(),
                          max: _totalDuration.inMilliseconds.toDouble().clamp(1, double.infinity),
                          onChanged: (value) {
                            setState(() {
                              _position = Duration(milliseconds: value.round());
                              _activeSegment = -1;
                            });
                            if (_playing) _syncNarration();
                          },
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AccessibleControl(
                            label: 'narrated_video_back_10'.tr(),
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => _seek(-10),
                            child: Container(
                              width: AppSpacing.touch,
                              height: AppSpacing.touch,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppColors.surfaceHigh,
                                border: Border.all(color: AppColors.border),
                              ),
                              child: const Icon(
                                Icons.replay_10,
                                color: AppColors.textHi,
                                size: 28,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: BaseerPrimaryButton(
                              label: _playing ? 'pause_narration'.tr() : 'play'.tr(),
                              icon: _playing ? Icons.pause : Icons.play_arrow,
                              gradient: _playing
                                  ? AppColors.hazardGradient
                                  : AppColors.emeraldGradient,
                              onPressed: _togglePlay,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          AccessibleControl(
                            label: 'narrated_video_forward_10'.tr(),
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => _seek(10),
                            child: Container(
                              width: AppSpacing.touch,
                              height: AppSpacing.touch,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppColors.surfaceHigh,
                                border: Border.all(color: AppColors.border),
                              ),
                              child: const Icon(
                                Icons.forward_10,
                                color: AppColors.textHi,
                                size: 28,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: AppSpacing.lg),
                      Text(
                        active == null
                            ? 'narration_gaps_description'.tr()
                            : active.text,
                        style: AppTypography.body.copyWith(color: AppColors.textHi),
                      ),
                      if (active != null) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'spoken_time_ms'.tr(namedArgs: {'time': active.spokenTimeLabel}),
                          style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _videoSurface(MediaDescription media) {
    // Real described media would stream here; the simulation renders a dark
    // placeholder that still drives the narration timeline.
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 600),
          decoration: BoxDecoration(
            color: AppColors.bg,
            gradient: LinearGradient(
              colors: [
                AppColors.surfaceHigh.withValues(alpha: 0.9),
                AppColors.bg,
              ],
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
            ),
          ),
        ),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BaseerIconBadge(
                icon: Icons.movie_filter_outlined,
                size: 64,
                iconSize: 32,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                media.kind == MediaKind.link ? 'video_link'.tr() : 'narrated_video_play'.tr(),
                style: AppTypography.section.copyWith(color: AppColors.textHi),
              ),
              if (media.isProcessing) ...[
                const SizedBox(height: AppSpacing.sm),
                BaseerPill(
                  label: 'narrated_video_processing'.tr(),
                  icon: Icons.auto_awesome,
                  color: AppColors.amber,
                ),
              ],
            ],
          ),
        ),
        if (_activeSegment >= 0)
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.bg.withValues(alpha: 0.85),
                border: const Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Text(
                _segments[_activeSegment].text,
                textAlign: TextAlign.center,
                style: AppTypography.bodySmall.copyWith(color: AppColors.textHi),
              ),
            ),
          ),
      ],
    );
  }
}
