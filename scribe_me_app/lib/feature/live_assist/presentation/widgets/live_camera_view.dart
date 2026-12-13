import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/frame_grabber.dart';
import '../../../../core/services/permission_service.dart';

/// Real device viewfinder for a Live Assist session.
///
/// This is the actual camera (`availableCameras()` → `CameraController` →
/// `CameraPreview`), not a simulated surface: the user has to be able to see the
/// live environment on screen. Every failure path (permission denied, no camera
/// hardware, busy device) is reported through [onUnavailable] so the caller can
/// keep the simulated session running instead of showing a black rectangle.
///
/// Lifecycle: the camera is released when the app goes to the background and
/// re-acquired on resume (Android revokes camera access for backgrounded apps),
/// and released when the tab is not the visible one (the shell hosts the tabs in
/// an `IndexedStack`, which disables tickers for hidden children).
class LiveCameraView extends StatefulWidget {
  const LiveCameraView({
    super.key,
    this.onReady,
    this.onUnavailable,
    this.lensDirection = CameraLensDirection.back,
  });

  /// Called once the preview is live.
  final VoidCallback? onReady;

  /// Called with a short reason when the preview cannot be shown.
  final ValueChanged<String>? onUnavailable;

  final CameraLensDirection lensDirection;

  @override
  State<LiveCameraView> createState() => _LiveCameraViewState();
}

class _LiveCameraViewState extends State<LiveCameraView>
    with WidgetsBindingObserver {
  CameraController? _controller;
  bool _starting = false;
  bool _capturing = false;
  bool _visible = true;
  String? _reason;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A hidden IndexedStack child has its ticker disabled; treat that as
    // "not visible" so the camera is only held by the foregrounded tab.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _visible) {
      _visible = visible;
      if (visible) {
        _start();
      } else {
        _stop();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _stop();
      case AppLifecycleState.resumed:
        if (_visible) _start();
    }
  }

  Future<void> _start() async {
    if (_starting || _controller != null || !mounted) return;
    _starting = true;
    try {
      final granted = await getIt<PermissionService>().ensureCamera();
      if (!granted) {
        _fail('camera_permission_denied');
        return;
      }
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _fail('no_camera_hardware');
        return;
      }
      final description = cameras.firstWhere(
        (camera) => camera.lensDirection == widget.lensDirection,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        description,
        // 720p: `medium` (480p) was too soft for the model to name small objects
        // or read printed text, which is exactly what the user needs described.
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      if (!mounted || !_visible) {
        await controller.dispose();
        return;
      }
      // Sharp, well-exposed frames: continuous autofocus + auto exposure. Both
      // are best-effort — some devices/lenses reject them.
      try {
        await controller.setFocusMode(FocusMode.auto);
      } on Object catch (e) {
        AppLogger.instance.log('camera', 'setFocusMode(auto) unsupported: $e');
      }
      try {
        await controller.setExposureMode(ExposureMode.auto);
      } on Object catch (e) {
        AppLogger.instance.log('camera', 'setExposureMode(auto) unsupported: $e');
      }
      try {
        await controller.setFlashMode(FlashMode.off);
      } on Object catch (_) {
        // Flash control is optional; ignore devices without one.
      }
      final preview = controller.value.previewSize;
      AppLogger.instance.log(
        'camera',
        'preview started lens=${description.lensDirection.name} '
            'name=${description.name} '
            'preview=${preview == null ? '?' : '${preview.width.toInt()}x${preview.height.toInt()}'}',
      );
      setState(() {
        _controller = controller;
        _reason = null;
      });
      // Let the Live Assist vision loop pull frames from this controller.
      getIt<FrameGrabber>().attach(_captureFrame);
      widget.onReady?.call();
    } on Object catch (e) {
      _fail('$e');
    } finally {
      _starting = false;
    }
  }

  void _fail(String reason) {
    AppLogger.instance.log('camera', 'preview unavailable: $reason');
    if (!mounted) return;
    setState(() => _reason = reason);
    widget.onUnavailable?.call(reason);
  }

  Future<void> _stop() async {
    final controller = _controller;
    _controller = null;
    getIt<FrameGrabber>().detach();
    if (controller == null) return;
    try {
      await controller.dispose();
      AppLogger.instance.log('camera', 'preview released');
    } on Object catch (e) {
      AppLogger.instance.log('camera', 'preview dispose failed: $e');
    }
  }

  /// One JPEG of what the camera is pointing at, for scene analysis.
  ///
  /// `takePicture()` is serialised (a second call while one is in flight returns
  /// null) because the camera plugin rejects overlapping captures.
  Future<Uint8List?> _captureFrame() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return null;
    if (_capturing) return null;
    _capturing = true;
    try {
      final file = await controller.takePicture();
      final bytes = await file.readAsBytes();
      AppLogger.instance.log('camera', 'frame captured (${bytes.length} bytes)');
      return bytes;
    } on Object catch (e) {
      AppLogger.instance.log('camera', 'takePicture failed: $e');
      return null;
    } finally {
      _capturing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      final preview = controller.value.previewSize;
      // previewSize is reported landscape-first; swap for a portrait surface and
      // cover the band so the viewfinder has no letterboxing.
      final width = preview?.height ?? 720;
      final height = preview?.width ?? 1280;
      return ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: width,
            height: height,
            child: CameraPreview(controller),
          ),
        ),
      );
    }
    return _placeholder(context);
  }

  Widget _placeholder(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.82),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _reason == null ? Icons.photo_camera_outlined : Icons.no_photography_outlined,
              color: Colors.white70,
              size: 28,
            ),
            const SizedBox(height: 8),
            Text(
              _reason == null ? 'Starting camera…' : 'Camera unavailable — simulated view',
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
            ),
            if (_reason != null) ...[
              const SizedBox(height: 4),
              Text(
                _reason!,
                style: theme.textTheme.labelSmall?.copyWith(color: Colors.white38),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
