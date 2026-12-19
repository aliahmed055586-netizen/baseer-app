import 'dart:async';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'tts_service.dart';
import 'vision_service.dart';

enum ScreenSession { off, requesting, manual, automatic }

/// A native projection cannot authorize itself: the in-app disclosure and
/// Android's per-session picker must both succeed before accepting any bytes.
class ScreenDescription extends ValueNotifier<ScreenSession> {
  ScreenDescription(this.vision, this.voice, this.signedIn) : super(ScreenSession.off) {
    channel.setMethodCallHandler(handle);
  }
  static const channel = MethodChannel('com.scribe_me.screen_share');
  final VisionService vision;
  final TtsService voice;
  final bool Function() signedIn;
  CancelToken? _request;
  bool _speaking = false;
  bool _disposed = false;
  bool _automatic = false;
  bool failed = false;

  Future<void> request({required bool automatic}) async {
    if (_disposed || value != ScreenSession.off || !signedIn()) return;
    _automatic = automatic;
    failed = false;
    value = ScreenSession.requesting;
    try {
      if (await channel.invokeMethod<bool>('requestProjection', {'automatic': automatic}) == true) return;
    } on Object { /* permission picker unavailable */ }
    _end(true);
  }

  @visibleForTesting
  Future<Object?> handle(MethodCall call) async {
    if (_disposed) return false;
    if (call.method == 'hostVisible') {
      _cancelFrame();
      return null;
    }
    if (call.method == 'ended') {
      _end(call.arguments == true);
      return null;
    }
    if (call.method == 'started') {
      if (value != ScreenSession.requesting || !signedIn() || call.arguments != _automatic) {
        await stop();
        return false;
      }
      value = _automatic ? ScreenSession.automatic : ScreenSession.manual;
      return true;
    }
    final bytes = call.arguments;
    if (call.method != 'frame' || bytes is! Uint8List || bytes.isEmpty ||
        bytes.length > 2500000 || _request != null || !signedIn() ||
        (value != ScreenSession.manual && value != ScreenSession.automatic)) return false;
    final token = CancelToken();
    _request = token;
    bool current() => !_disposed && identical(_request, token) && !token.isCancelled && signedIn();
    try {
      final result = await vision.describeScreen(bytes, token).timeout(const Duration(seconds: 10));
      if (!current() || !result.hasText || result.source != VisionSource.remote) return false;
      final text = result.text!.trim();
      if (text == 'PRIVATE' || text == 'EMPTY' || text.length > 600) return false;
      _speaking = true;
      return await voice.speakWhileCurrent(text, localeCode: 'ar', valid: current);
    } on Object {
      return false;
    } finally {
      token.cancel();
      if (identical(_request, token)) {
        _request = null;
        _speaking = false;
      }
    }
  }

  void _cancelFrame() {
    _request?.cancel();
    _request = null;
    if (_speaking) unawaited(voice.stop());
    _speaking = false;
  }

  void _end(bool error) {
    if (_disposed) return;
    _cancelFrame();
    failed = error;
    value = ScreenSession.off;
  }

  Future<void> stop() async {
    _end(false);
    try { await channel.invokeMethod<bool>('stopService'); } on Object { /* host gone */ }
  }

  @override
  void dispose() {
    if (value != ScreenSession.off) unawaited(stop());
    _disposed = true;
    channel.setMethodCallHandler(null);
    super.dispose();
  }
}
