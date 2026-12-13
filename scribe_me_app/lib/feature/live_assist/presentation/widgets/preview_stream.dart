import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

import '../../../../core/services/app_logger.dart';
import '../../../../core/services/scene_monitor.dart';

/// A pull samples the *next* preview frame. At most one encoder and one
/// detector task are in progress. All other camera buffers are dropped.
class PreviewStream {
  PreviewStream(
    this.camera,
    this.monitoring,
    this.onScene,
    this.onObject,
    this.onFailure,
  );
  static const _native = MethodChannel('baseer/preview');
  final CameraController camera;
  final bool Function() monitoring;
  final void Function(SceneEvent) onScene;
  final void Function() onObject;
  final void Function() onFailure;
  final _clock = Stopwatch()..start();
  final _monitor = SceneMonitor();
  Completer<Uint8List?>? _next;
  bool _detail = false, _encoding = false, _detecting = false, _closed = false;
  int _trackerEpoch = 0;
  int _lastProbe = -200,
      _lastDetection = -300,
      _lastFrame = 0,
      _retryDetector = 0,
      _epoch = 0;
  Timer? _watchdog;

  Future<void> start() async {
    await camera.startImageStream(_frame);
    if (_closed) return;
    _lastFrame = _clock.elapsedMilliseconds;
    _watchdog = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (!_closed && _clock.elapsedMilliseconds - _lastFrame > 1200)
        onFailure();
    });
  }

  Future<Uint8List?> grab({bool detail = false}) {
    if (_closed || _monitor.obscured) return Future.value(null);
    if (_next != null) return _next!.future;
    final pending = Completer<Uint8List?>();
    _next = pending;
    _detail = detail;
    return pending.future.timeout(
      const Duration(milliseconds: 1050),
      onTimeout: () {
        if (identical(_next, pending)) _next = null;
        if (!_closed) onFailure();
        return null;
      },
    );
  }

  void _frame(CameraImage image) {
    if (_closed) return;
    final now = _clock.elapsedMilliseconds;
    _lastFrame = now;
    final request = _next;
    if ((request == null || _encoding) && now - _lastProbe < 150) return;
    if (image.planes.length != 3) {
      onFailure();
      return;
    }
    final angle = switch (camera.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final sensor = camera.description.sensorOrientation;
    final rotation = (sensor - angle + 360) % 360;
    if (now - _lastProbe >= 150 || request != null && !_encoding) {
      _lastProbe = now;
      final y = image.planes.first;
      final SceneEvent event;
      try {
        event = _monitor.inspect(
          y.bytes,
          image.width,
          image.height,
          y.bytesPerRow,
          y.bytesPerPixel ?? 1,
          rotation,
        );
      } on FormatException {
        onFailure();
        return;
      }
      if (event != SceneEvent.unchanged) {
        _epoch++;
        if (monitoring()) resetTracking();
        if (event == SceneEvent.obscured || event == SceneEvent.changed)
          _finish(request, null);
        onScene(event);
        return;
      }
    }
    if (_monitor.obscured) return;
    final detect =
        monitoring() &&
        !_detecting &&
        now >= _retryDetector &&
        now - _lastDetection >= 260;
    if (!detect && (request == null || _encoding)) return;
    final args = <String, Object>{
      'width': image.width,
      'height': image.height,
      'rotation': rotation,
      'planes': [
        for (final p in image.planes)
          {
            'bytes': p.bytes,
            'row': p.bytesPerRow,
            'stride': p.bytesPerPixel ?? 1,
          },
      ],
    };
    if (request != null && !_encoding) {
      _encoding = true;
      unawaited(_encode({...args, 'detail': _detail, 'walking': monitoring()}, request, _epoch, now));
    } else if (detect) {
      _lastDetection = now;
      _detecting = true;
      unawaited(_detect(args, _epoch, now));
    }
  }

  void _finish(Completer<Uint8List?>? target, Uint8List? bytes) {
    if (target == null || !identical(_next, target)) return;
    _next = null;
    target.complete(bytes);
  }

  Future<void> _encode(
    Map<String, Object> args,
    Completer<Uint8List?> request,
    int epoch,
    int start,
  ) async {
    try {
      final bytes = await _native.invokeMethod<Uint8List>('jpeg', args);
      if (_closed || epoch != _epoch) return;
      if (bytes == null || bytes.isEmpty) {
        onFailure();
        return;
      }
      AppLogger.instance.log(
        'camera',
        'preview JPEG ${_clock.elapsedMilliseconds - start}ms ${bytes.length}B',
      );
      _finish(request, bytes);
    } on Object {
      if (!_closed) onFailure();
    } finally {
      _encoding = false;
      _finish(request, null);
    }
  }

  Future<void> _detect(Map<String, Object> args, int epoch, int start) async {
    final tracker = _trackerEpoch;
    try {
      final found = await _native.invokeMethod<bool>('detect', args);
      if (found == true &&
          tracker == _trackerEpoch &&
          !_closed &&
          epoch == _epoch &&
          monitoring() &&
          _clock.elapsedMilliseconds - start <= 500) {
        AppLogger.instance.log(
          'camera',
          'local object ${_clock.elapsedMilliseconds - start}ms',
        );
        onObject();
      }
    } on Object {
      _retryDetector = _clock.elapsedMilliseconds + 15000;
      AppLogger.instance.log('camera', 'local tracker unavailable');
    } finally {
      _detecting = false;
    }
  }

  void resetTracking() {
    _trackerEpoch++;
    unawaited(_reset('clearTracker'));
  }

  Future<void> _reset(String method) async {
    try {
      await _native.invokeMethod<void>(method);
    } on Object {}
  }

  void close() {
    _closed = true;
    _watchdog?.cancel();
    _epoch++;
    _finish(_next, null);
    unawaited(_reset('reset'));
  }
}
