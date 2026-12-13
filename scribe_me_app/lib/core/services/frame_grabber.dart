import 'dart:async';
import 'dart:typed_data';

/// Shared camera source. Never cache a finished frame or return a capture
/// belonging to a previous camera lifecycle. Concurrent readers share one shot.
class FrameGrabber {
  Future<Uint8List?> Function()? _capture;
  Future<Uint8List?>? _pending;
  Future<Uint8List?> Function()? _detail;
  bool get usesPreview => _detail != null;
  Completer<void> _ready = Completer<void>();
  int _revision = 0;
  int get revision => _revision;
  bool get isAttached => _capture != null;

  void attach(
    Future<Uint8List?> Function() capture, {
    Future<Uint8List?> Function()? detail,
  }) {
    _detail = detail;
    _revision++;
    _pending = null;
    _capture = capture;
    if (!_ready.isCompleted) _ready.complete();
  }

  void detach() {
    _revision++;
    _capture = null;
    _detail = null;
    _pending = null;
    if (!_ready.isCompleted) _ready.complete();
    _ready = Completer<void>();
  }

  Future<void> waitForCamera() async {
    if (!isAttached) {
      await _ready.future.timeout(const Duration(seconds: 4), onTimeout: () {});
    }
  }

  /// Never give a text query the reduced frame of a concurrent scene request.
  Future<Uint8List?> grabDetail() async {
    final detail = _detail;
    if (detail == null) return grab();
    final version = _revision;
    if (_pending != null) await _pending;
    if (version != _revision) return null;
    return _pending ??= _read(detail, version);
  }

  Future<Uint8List?> grab() {
    final capture = _capture;
    if (capture == null) return Future.value(null);
    return _pending ??= _read(capture, _revision);
  }

  Future<Uint8List?> _read(
    Future<Uint8List?> Function() capture,
    int revision,
  ) async {
    try {
      final bytes = await Future.sync(
        capture,
      ).timeout(const Duration(seconds: 2));
      return revision == _revision && bytes != null && bytes.isNotEmpty
          ? bytes
          : null;
    } on Object {
      return null;
    } finally {
      if (revision == _revision) _pending = null;
    }
  }
}
