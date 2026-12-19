import 'dart:async';
import 'dart:io';
import 'preview_stream.dart';
import '../../../../core/services/scene_monitor.dart';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:device_info_plus/device_info_plus.dart';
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
/// report loss of vision instead of inventing a scene.
///
/// Lifecycle: the camera is released when the app goes to the background and
/// re-acquired on resume (Android revokes camera access for backgrounded apps),
/// and released when the tab is not the visible one (the shell hosts the tabs in
/// an `IndexedStack`, which disables tickers for hidden children).
class LiveCameraView extends StatefulWidget {
  const LiveCameraView({
    super.key,
    this.onReady,
    this.onScene,
    this.onObject,
    this.monitoring = false,
    this.onUnavailable,
    this.onSuspended,
    this.lensDirection = CameraLensDirection.back,
  });

  /// Called once the preview is live.
  final ValueChanged<SceneEvent>? onScene;
  final VoidCallback? onObject;
  final bool monitoring;
  final VoidCallback? onReady;
  final VoidCallback? onSuspended;

  /// Called with a short reason when the preview cannot be shown.
  final ValueChanged<String>? onUnavailable;

  final CameraLensDirection lensDirection;

  @override
  State<LiveCameraView> createState() => _LiveCameraViewState();
}

class _LiveCameraViewState extends State<LiveCameraView>
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin<LiveCameraView> {
  @override
  bool get wantKeepAlive => true;

  CameraController? _controller;
  PreviewStream? _stream;
  bool _stillOnly = false;
  Future<void>? _release;
  bool _starting = false;

  @override
  void didUpdateWidget(covariant LiveCameraView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.monitoring != widget.monitoring) _stream?.resetTracking();
  }

  bool _foreground = true;
  int _revision = 0;
  bool _capturing = false;
  bool _visible = false;
  String? _reason;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A hidden IndexedStack child has its ticker disabled; treat that as
    // "not visible" so the camera is only held by the foregrounded tab.
    final visible = TickerMode.of(context);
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
    _foreground = state == AppLifecycleState.resumed;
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

  // Probe once per view. Failure to read device metadata must not block vision.
  late final Future<bool> _compact = _needsCompactCapture();

  Future<bool> _needsCompactCapture() async {
    if (!Platform.isAndroid) return false;
    try {
      final info = await DeviceInfoPlugin().androidInfo.timeout(
        const Duration(milliseconds: 500),
      );
      return info.isLowRamDevice ||
          (info.physicalRamSize > 0 && info.physicalRamSize <= 3072);
    } on Object {
      return true;
    }
  }

  Future<void> _start() async {
    if (!_foreground ||
        !_visible ||
        _starting ||
        _controller != null ||
        !mounted)
      return;
    _starting = true;
    final revision = _revision;
    CameraController? pending;
    try {
      await _release;
      if (!mounted || revision != _revision) return;
      final granted = await getIt<PermissionService>().ensureCamera();
      if (!mounted || revision != _revision) return;
      if (!granted) {
        _fail('camera_permission_denied');
        return;
      }
      final cameras = await availableCameras().timeout(
        const Duration(seconds: 5),
      );
      if (!mounted || revision != _revision) return;
      if (cameras.isEmpty) {
        _fail('no_camera_hardware');
        return;
      }
      final description = cameras.firstWhere(
        (camera) => camera.lensDirection == widget.lensDirection,
        orElse: () => throw StateError('Requested camera unavailable'),
      );
      final compact = await _compact;
      if (!mounted || revision != _revision) return;
      // Keep the same rear lens. Retry only resolution failures, never permission errors.
      for (final preset in [
        if (!compact) ResolutionPreset.high,
        ResolutionPreset.medium,
      ]) {
        final candidate = CameraController(
          description,
          preset,
          enableAudio: false,
          imageFormatGroup: _canStream
              ? ImageFormatGroup.yuv420
              : ImageFormatGroup.jpeg,
        );
        pending = candidate;
        try {
          await candidate.initialize().timeout(const Duration(seconds: 8));
          break;
        } on CameraException catch (error) {
          if (error.code.startsWith('CameraAccess')) rethrow;
          if (preset == ResolutionPreset.medium) {
            if (!_canStream) rethrow;
            _stillOnly = true;
            _revision++;
            return;
          }
          await candidate.dispose();
          pending = null;
          if (!mounted || revision != _revision) return;
        }
      }
      final controller = pending;
      if (!mounted || revision != _revision || controller == null) return;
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
        AppLogger.instance.log(
          'camera',
          'setExposureMode(auto) unsupported: $e',
        );
      }
      try {
        await controller.setFlashMode(FlashMode.off);
      } on Object catch (_) {
        // Flash control is optional; ignore devices without one.
      }
      if (!mounted || revision != _revision) return;
      pending = null;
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
      final frames = getIt<FrameGrabber>();
      if (_canStream && controller.supportsImageStreaming()) {
        late final PreviewStream stream;
        stream = PreviewStream(
          controller,
          () => widget.monitoring,
          (event) => widget.onScene?.call(event),
          () => widget.onObject?.call(),
          () {
            if (identical(stream, _stream)) unawaited(_useStills());
          },
        );
        _stream = stream;
        try {
          await stream.start().timeout(const Duration(seconds: 3));
        } on Object {
          if (identical(_stream, stream)) await _useStills();
          return;
        }
        if (!mounted || revision != _revision || !identical(stream, _stream))
          return;
        frames.attach(
          () => stream.grab(),
          detail: () => stream.grab(detail: true),
        );
      } else {
        frames.attach(_captureFrame);
      }
      widget.onReady?.call();
    } on Object catch (e) {
      if (revision == _revision) _fail('$e');
    } finally {
      try {
        await pending?.dispose();
      } on Object {
        AppLogger.instance.log('camera', 'initialization cleanup failed');
      }
      _starting = false;
      if (mounted && revision != _revision) _start();
    }
  }

  bool get _canStream =>
      Platform.isAndroid &&
      !_stillOnly &&
      widget.lensDirection == CameraLensDirection.back;

  Future<void> _useStills() async {
    _stillOnly = true;
    AppLogger.instance.log(
      'camera',
      'preview analysis unsupported or stalled; using still captures',
    );
    await _stop();
    if (mounted && _visible && _foreground) unawaited(_start());
  }

  void _fail(String reason) {
    AppLogger.instance.log('camera', 'preview unavailable: $reason');
    if (!mounted) return;
    setState(() => _reason = reason);
    widget.onUnavailable?.call(reason);
  }

  Future<void> _stop() async {
    _revision++;
    final controller = _controller;
    _controller = null;
    _stream?.close();
    _stream = null;
    if (controller == null) return;
    getIt<FrameGrabber>().detach();
    widget.onSuspended?.call();
    await (_release = _disposeCamera(controller));
  }

  Future<void> _disposeCamera(CameraController controller) async {
    if (controller.value.isStreamingImages) {
      try {
        await controller.stopImageStream().timeout(
          const Duration(milliseconds: 800),
        );
      } on Object {
        AppLogger.instance.log('camera', 'stream stop failed');
      }
    }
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
      return await _captureAndDelete(controller).timeout(const Duration(milliseconds: 1900));
    } on Object catch (e) {
      AppLogger.instance.log('camera', 'takePicture failed: $e');
      return null;
    } finally {
      _capturing = false;
    }
  }

  // Even a late native result must have its temporary file removed.
  Future<Uint8List> _captureAndDelete(CameraController controller) async {
      final file = await controller.takePicture();
      final Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } finally {
        try {
          await File(file.path).delete();
        } on FileSystemException {
          AppLogger.instance.log('camera', 'temporary frame cleanup failed');
        }
      }
      AppLogger.instance.log(
        'camera',
        'frame captured (${bytes.length} bytes)',
      );
      return bytes;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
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
              _reason == null
                  ? Icons.photo_camera_outlined
                  : Icons.no_photography_outlined,
              color: Colors.white70,
              size: 28,
            ),
            const SizedBox(height: 8),
            Text(
              _reason == null ? 'جاري تشغيل الكاميرا…' : 'الكاميرا غير متاحة',
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
            ),
            if (_reason != null) ...[
              const SizedBox(height: 4),
              Text(
                _reason!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: Colors.white38,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
