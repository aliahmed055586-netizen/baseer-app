import 'dart:async';

import 'package:flutter/services.dart';

import 'app_logger.dart';
import 'vibration_service.dart';

/// Dart side of the native platform-channel contract (see NATIVE_LAYER.md).
///
/// Channels implemented by the Kotlin host app:
///   com.scribe_me.share/{pdf,pptx,image}
///   com.scribe_me.aec                   (AcousticEchoCanceler)
///   com.scribe_me.screen_share          (mediaProjection foreground service)
///   com.scribe_me.audio_recording       (microphone foreground service)
///   com.scribe_me.audio_routing         (AudioManager / Bluetooth SCO)
///   live_assist/meta_glasses/{methods,session,frames,audio_ready}
class PlatformBridge implements VibrationBackend {
  PlatformBridge();

  static const MethodChannel _sharePdf = MethodChannel('com.scribe_me.share/pdf');
  static const MethodChannel _sharePptx = MethodChannel('com.scribe_me.share/pptx');
  static const MethodChannel _shareImage = MethodChannel('com.scribe_me.share/image');
  static const MethodChannel _aec = MethodChannel('com.scribe_me.aec');
  static const MethodChannel _screenShare = MethodChannel('com.scribe_me.screen_share');
  static const MethodChannel _audioRecording = MethodChannel('com.scribe_me.audio_recording');
  static const MethodChannel _audioRouting = MethodChannel('com.scribe_me.audio_routing');
  static const MethodChannel _vibration = MethodChannel('com.scribe_me.vibration');

  // ------------------------------------------------------------------ vibration
  /// Native `Vibrator` — works even when system touch-feedback haptics are off.
  @override
  Future<bool> hasVibrator() async => (await _invoke<bool>(_vibration, 'hasVibrator')) ?? false;

  @override
  Future<bool> vibrateOneShot({int durationMs = 80, int amplitude = 255}) async =>
      (await _invoke<bool>(_vibration, 'oneShot', {
        'durationMs': durationMs,
        'amplitude': amplitude,
      })) ??
      false;

  @override
  Future<bool> vibrateWaveform({required List<int> pattern, List<int>? amplitudes}) async =>
      (await _invoke<bool>(_vibration, 'waveform', {
        'pattern': pattern,
        'amplitudes': amplitudes,
      })) ??
      false;

  @override
  Future<bool> cancelVibration() async => (await _invoke<bool>(_vibration, 'cancel')) ?? false;

  // ------------------------------------------------------------------ share-in
  Future<String?> takeSharedPdf() => _invoke<String>(_sharePdf, 'getSharedPdf');
  Future<String?> takeSharedPptx() => _invoke<String>(_sharePptx, 'getSharedPptx');

  Future<List<String>> takeSharedImages() async {
    final result = await _invoke<List<dynamic>>(_shareImage, 'getSharedImages');
    return result?.cast<String>() ?? const <String>[];
  }

  Future<String?> takeSharedImage() => _invoke<String>(_shareImage, 'getSharedImage');

  Future<List<String>> takeSharedLinks() async {
    final result = await _invoke<List<dynamic>>(_shareImage, 'getSharedLinks');
    return result?.cast<String>() ?? const <String>[];
  }

  // ------------------------------------------------------------------ audio fx
  Future<bool> enableAec() async => (await _invoke<bool>(_aec, 'enableAEC')) ?? false;
  Future<bool> disableAec() async => (await _invoke<bool>(_aec, 'disableAEC')) ?? false;
  Future<bool> enableNoiseSuppressor() async =>
      (await _invoke<bool>(_aec, 'enableNoiseSuppressor')) ?? false;
  Future<bool> disableNoiseSuppressor() async =>
      (await _invoke<bool>(_aec, 'disableNoiseSuppressor')) ?? false;

  // ------------------------------------------------------- foreground services
  Future<bool> startScreenShareService() async {
    final accepted = (await _invoke<bool>(_screenShare, 'startService')) ?? false;
    if (!accepted) return false;
    for (var attempt = 0; attempt < 6; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (await isScreenShareRunning()) return true;
    }
    return false;
  }
  Future<bool> stopScreenShareService() async =>
      (await _invoke<bool>(_screenShare, 'stopService')) ?? false;
  Future<bool> isScreenShareRunning() async =>
      (await _invoke<bool>(_screenShare, 'isRunning')) ?? false;

  /// Starts the microphone foreground service and confirms it actually survived.
  ///
  /// `startForegroundService` only proves the intent was delivered; the service
  /// can still be refused inside `onStartCommand` (typed FGS rules). Poll
  /// [isAudioRecordingRunning] briefly so callers get the real outcome.
  Future<bool> startAudioRecordingService() async {
    final accepted = (await _invoke<bool>(_audioRecording, 'startAudioService')) ?? false;
    if (!accepted) return false;
    for (var attempt = 0; attempt < 6; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (await isAudioRecordingRunning()) return true;
    }
    return false;
  }

  Future<bool> stopAudioRecordingService() async =>
      (await _invoke<bool>(_audioRecording, 'stopAudioService')) ?? false;

  /// True while the typed microphone foreground service is actually running.
  Future<bool> isAudioRecordingRunning() async =>
      (await _invoke<bool>(_audioRecording, 'isRunning')) ?? false;

  /// Why the last microphone service start was refused (null when it succeeded).
  Future<String?> audioServiceLastError() => _invoke<String>(_audioRecording, 'lastError');

  /// Why the last screen-share service start was refused (null when it succeeded).
  Future<String?> screenShareLastError() => _invoke<String>(_screenShare, 'lastError');

  // ------------------------------------------------------------ audio routing
  Future<bool> setSpeakerphoneOn(bool enable) async =>
      (await _invoke<bool>(_audioRouting, 'setSpeakerphoneOn', {'enable': enable})) ?? false;
  Future<bool> checkBluetoothHeadset() async =>
      (await _invoke<bool>(_audioRouting, 'checkBluetoothHeadset')) ?? false;
  Future<String> setBluetoothPreferred(bool enable) async =>
      (await _invoke<String>(_audioRouting, 'setBluetoothPreferred', {'enable': enable})) ??
      'unsupported';

  Future<T?> _invoke<T>(MethodChannel channel, String method, [Object? args]) async {
    try {
      return await channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      AppLogger.instance.log('bridge', 'missing plugin ${channel.name}#$method (non-Android host)');
      return null;
    } on PlatformException catch (e) {
      AppLogger.instance.log('bridge', '${channel.name}#$method failed: ${e.code} ${e.message}');
      return null;
    }
  }
}
