import 'dart:typed_data';

import 'app_logger.dart';

/// Hands camera frames to whoever needs them (Live Assist's vision loop).
///
/// The `CameraController` is owned by `LiveCameraView` (it has to be — it is the
/// widget that knows about the lifecycle), so the widget registers its capture
/// callback here and the cubit asks for a frame without touching the widget tree.
/// When no camera is attached, [grab] returns null and the caller falls back to a
/// simulated / status-only session.
class FrameGrabber {
  FrameGrabber();

  Future<Uint8List?> Function()? _capture;

  bool get isAttached => _capture != null;

  /// Called by the viewfinder once the preview is live.
  void attach(Future<Uint8List?> Function() capture) {
    _capture = capture;
    AppLogger.instance.log('camera', 'frame source attached');
  }

  /// Called on dispose / when the preview is released.
  void detach() {
    if (_capture == null) return;
    _capture = null;
    AppLogger.instance.log('camera', 'frame source detached');
  }

  /// One JPEG frame, or null when there is no camera (or capture failed).
  Future<Uint8List?> grab() async {
    final capture = _capture;
    if (capture == null) return null;
    try {
      return await capture();
    } on Object catch (e) {
      AppLogger.instance.log('camera', 'frame grab failed: $e');
      return null;
    }
  }
}
