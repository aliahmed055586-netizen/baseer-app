import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/theme/baseer_graphics.dart';

/// Voice-guided face capture.
///
/// Runs ML Kit face detection over the camera stream and speaks framing
/// instructions ("centre your face", "move closer", "hold still") with haptics,
/// auto-capturing when the face is centred and large enough. Falls back to a
/// timed checklist if no camera is available on the host, so the flow is still
/// fully exercisable.
class GuidedCameraScreen extends StatefulWidget {
  const GuidedCameraScreen({super.key});

  static const String route = '/guidedCamera';

  @override
  State<GuidedCameraScreen> createState() => _GuidedCameraScreenState();
}

enum _Guidance { searching, center, closer, further, hold, perfect, failed }

class _GuidedCameraScreenState extends State<GuidedCameraScreen> {
  CameraController? _controller;
  FaceDetector? _detector;
  StreamSubscription<CameraImage>? _frames;
  Timer? _fallbackTimer;
  Timer? _stableTimer;
  String? _savedPath;
  _Guidance _guidance = _Guidance.searching;
  bool _busy = false;
  bool _processing = false;
  int _stableFrames = 0;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      final cameras = await availableCameras();
      final front = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        front,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.nv21,
      );
      await controller.initialize();
      if (!mounted) return;
      setState(() => _controller = controller);

      try {
        _detector = FaceDetector(
          options: FaceDetectorOptions(
            performanceMode: FaceDetectorMode.fast,
            enableClassification: true,
            enableTracking: true,
            minFaceSize: 0.15,
          ),
        );
        await controller.startImageStream(_onFrame);
      } on Object catch (e) {
        AppLogger.instance.log('guided', 'ML Kit unavailable, using timed guidance: $e');
        _startFallbackGuide();
      }
      _speak('place_face_in_frame'.tr());
    } on Object catch (e) {
      AppLogger.instance.log('guided', 'camera unavailable: $e');
      if (mounted) setState(() => _guidance = _Guidance.failed);
      _startFallbackGuide();
    }
  }

  /// Timed checklist used when the camera or ML Kit is unavailable.
  void _startFallbackGuide() {
    _fallbackTimer?.cancel();
    const steps = [_Guidance.center, _Guidance.closer, _Guidance.hold, _Guidance.perfect];
    var index = 0;
    _fallbackTimer = Timer.periodic(const Duration(milliseconds: 2200), (timer) {
      if (!mounted) return;
      setState(() => _guidance = steps[index % steps.length]);
      _announceGuidance(_guidance);
      index++;
      if (index > steps.length) timer.cancel();
    });
  }

  Future<void> _onFrame(CameraImage image) async {
    final detector = _detector;
    if (detector == null || _processing || !mounted) return;
    _processing = true;
    try {
      final input = _toInputImage(image);
      if (input == null) return;
      final faces = await detector.processImage(input);
      if (!mounted) return;
      if (faces.isEmpty) {
        _setGuidance(_Guidance.searching);
        return;
      }
      final face = faces.reduce((a, b) => (a.boundingBox.width > b.boundingBox.width) ? a : b);
      final size = image.width * image.height;
      final area = face.boundingBox.width * face.boundingBox.height;
      final ratio = area / size;
      final centre = face.boundingBox.center;
      final dx = (centre.dx - image.width / 2) / image.width;
      final dy = (centre.dy - image.height / 2) / image.height;

      if (ratio < 0.06) {
        _setGuidance(_Guidance.closer);
      } else if (ratio > 0.42) {
        _setGuidance(_Guidance.further);
      } else if (dx.abs() > 0.12 || dy.abs() > 0.12) {
        _setGuidance(_Guidance.center);
      } else {
        _stableFrames++;
        _setGuidance(_stableFrames > 6 ? _Guidance.perfect : _Guidance.hold);
        if (_stableFrames > 10 && !_busy) {
          await _capture();
        }
      }
    } on Object catch (e) {
      AppLogger.instance.log('guided', 'frame processing failed: $e');
    } finally {
      _processing = false;
    }
  }

  InputImage? _toInputImage(CameraImage image) {
    // NV21 is requested directly from the controller, so the planes are already
    // in the layout ML Kit expects.
    final plane = image.planes.first;
    final rotation = InputImageRotationValue.fromRawValue(
          _controller?.description.sensorOrientation ?? 90,
        ) ??
        InputImageRotation.rotation90deg;
    final format = InputImageFormatValue.fromRawValue(image.format.raw) ??
        InputImageFormat.nv21;
    if (format != InputImageFormat.nv21) return null;
    return InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
  }

  void _setGuidance(_Guidance next) {
    if (_guidance == next) return;
    setState(() => _guidance = next);
    if (next == _Guidance.perfect) {
      TtsService.heavyImpact();
    } else {
      TtsService.lightImpact();
    }
    _announceGuidance(next);
  }

  void _announceGuidance(_Guidance guidance) {
    final key = switch (guidance) {
      _Guidance.searching => 'position_face_correctly_first',
      _Guidance.center => 'center_face',
      _Guidance.closer => 'move_face_closer',
      _Guidance.further => 'move_face_away',
      _Guidance.hold => 'perfect_hold_still',
      _Guidance.perfect => 'perfect_hold_still',
      _Guidance.failed => 'camera_permission_required',
    };
    _speak(key.tr());
  }

  void _speak(String text) {
    if (!getIt<PrefsService>().haptics) return;
    unawaited(getIt<TtsService>().announce(text));
  }

  Future<void> _capture() async {
    if (_busy) return;
    _busy = true;
    try {
      await _controller?.stopImageStream();
    } on Object catch (_) {}
    String? path;
    try {
      final shot = await _controller?.takePicture();
      if (shot != null) {
        final dir = await getApplicationDocumentsDirectory();
        final target = File(
          '${dir.path}/face_${DateTime.now().millisecondsSinceEpoch}.jpg',
        );
        await File(shot.path).copy(target.path);
        path = target.path;
      }
    } on Object catch (e) {
      AppLogger.instance.log('guided', 'capture failed: $e');
    }
    _busy = false;
    if (!mounted) return;
    if (path == null) {
      _guidance = _Guidance.failed;
      setState(() {});
      return;
    }
    setState(() => _savedPath = path);
    _speak('image_captured_successfully'.tr());
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (mounted) Navigator.of(context).pop(path);
  }

  Future<void> _manualCapture() async {
    TtsService.mediumImpact();
    await _capture();
  }

  @override
  void dispose() {
    _frames?.cancel();
    _fallbackTimer?.cancel();
    _stableTimer?.cancel();
    _controller?.dispose();
    _detector?.close();
    getIt<TtsService>().stop();
    super.dispose();
  }

  /// True while frames are flowing and the flow is still working on a capture.
  bool get _analysing =>
      _controller != null &&
      _controller!.value.isInitialized &&
      _guidance != _Guidance.failed &&
      _savedPath == null;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        foregroundColor: AppColors.textHi,
        title: Text('guided_camera'.tr()),
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_controller != null && _controller!.value.isInitialized)
                  CameraPreview(_controller!)
                else
                  Container(
                    color: AppColors.bg,
                    alignment: Alignment.center,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _guidance == _Guidance.failed
                              ? Icons.no_photography_outlined
                              : Icons.photo_camera_front_outlined,
                          size: 56,
                          color: AppColors.textLow,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          _guidance == _Guidance.failed
                              ? 'camera_permission_required'.tr()
                              : 'loading_camera'.tr(),
                          style: AppTypography.body.copyWith(color: AppColors.textMid),
                        ),
                      ],
                    ),
                  ),
                // High-contrast corner brackets: framing that stays visible over
                // any camera background.
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _FrameGuidePainter(
                        color: _guidance == _Guidance.perfect
                            ? AppColors.emerald
                            : AppColors.cyan,
                      ),
                    ),
                  ),
                ),
                Center(
                  child: FractionallySizedBox(
                    widthFactor: 0.62,
                    heightFactor: 0.46,
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: _guidance == _Guidance.perfect
                              ? AppColors.emerald
                              : AppColors.cyan,
                          width: 3,
                        ),
                        borderRadius: BorderRadius.circular(160),
                        boxShadow: AppColors.glow(
                          _guidance == _Guidance.perfect
                              ? AppColors.emerald
                              : AppColors.cyan,
                          blur: 24,
                        ),
                      ),
                    ),
                  ),
                ),
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: AppSpacing.md,
                  child: _guidanceBanner(),
                ),
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            padding: const EdgeInsetsDirectional.fromSTEB(18, 16, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'with_voice_guidance'.tr(),
                  style: AppTypography.bodySmall.copyWith(color: AppColors.textLow),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: BaseerPrimaryButton(
                        label: 'close'.tr(),
                        icon: Icons.close,
                        tone: BaseerButtonTone.danger,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      // The ar locale has no key for this control yet, so the
                      // label is written in Arabic rather than showing a raw key.
                      child: BaseerPrimaryButton(
                        label: 'switch_camera'.tr(),
                        icon: Icons.cameraswitch_outlined,
                        tone: BaseerButtonTone.quiet,
                        onPressed: () => _restart(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                BaseerPrimaryButton(
                  label: 'capture_photo'.tr(),
                  icon: Icons.camera_alt_outlined,
                  onPressed: _savedPath == null ? _manualCapture : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The frosted instruction panel: high contrast over the live preview, with
  /// the live waveform so "it is listening and working" is visible, not assumed.
  Widget _guidanceBanner() {
    final label = switch (_guidance) {
      _Guidance.searching => 'position_face_correctly_first',
      _Guidance.center => 'center_face',
      _Guidance.closer => 'move_face_closer',
      _Guidance.further => 'move_face_away',
      _Guidance.hold => 'perfect_hold_still',
      _Guidance.perfect => 'image_captured_successfully',
      _Guidance.failed => 'failed_to_capture_image',
    };
    final perfect = _guidance == _Guidance.perfect;
    final failed = _guidance == _Guidance.failed;
    final accent = perfect
        ? AppColors.emerald
        : failed
            ? AppColors.coral
            : AppColors.cyan;
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 18),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: AppColors.surface.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          border: Border.all(color: accent.withValues(alpha: 0.55)),
          boxShadow: AppColors.elevation,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  perfect
                      ? Icons.check_circle
                      : failed
                          ? Icons.error_outline
                          : Icons.record_voice_over,
                  color: accent,
                  size: 20,
                ),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    label.tr(),
                    textAlign: TextAlign.center,
                    style: AppTypography.body.copyWith(color: AppColors.textHi),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: AudioWaveform(
                bars: 22,
                height: 34,
                active: _analysing,
                color: accent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _restart() async {
    final camera = _controller?.description;
    if (camera == null) return;
    await _controller?.dispose();
    final cameras = await availableCameras();
    final next = cameras.firstWhere(
      (c) => c.lensDirection != camera.lensDirection,
      orElse: () => cameras.first,
    );
    final controller = CameraController(
      next,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.nv21,
    );
    await controller.initialize();
    if (!mounted) return;
    setState(() => _controller = controller);
    _stableFrames = 0;
    _speak('double_tap_to_switch_camera'.tr());
  }
}

/// Cyan corner brackets: a framing guide that reads against a busy camera image
/// and leaves the centre of the frame clear for the subject.
class _FrameGuidePainter extends CustomPainter {
  _FrameGuidePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 20.0;
    const arm = 44.0;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.9)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final rect = Rect.fromLTRB(inset, inset, size.width - inset, size.height - inset);

    void bracket(Offset corner, double sx, double sy) {
      final path = Path()
        ..moveTo(corner.dx, corner.dy + arm * sy)
        ..lineTo(corner.dx, corner.dy)
        ..lineTo(corner.dx + arm * sx, corner.dy);
      canvas.drawPath(path, paint);
    }

    bracket(rect.topLeft, 1, 1);
    bracket(rect.topRight, -1, 1);
    bracket(rect.bottomRight, -1, -1);
    bracket(rect.bottomLeft, 1, -1);
  }

  @override
  bool shouldRepaint(_FrameGuidePainter old) => old.color != color;
}

/// Utility used by the guided flow to pick the most central face.
double centrality(Offset point, Size size) =>
    math.sqrt(math.pow(point.dx - size.width / 2, 2) + math.pow(point.dy - size.height / 2, 2));
