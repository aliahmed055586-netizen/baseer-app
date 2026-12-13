import 'dart:async';

import 'package:flutter/services.dart' show HapticFeedback;

import 'app_logger.dart';
import 'platform_bridge.dart';
import 'vision_service.dart';

/// What the service needs from the platform. Implemented by [PlatformBridge]
/// (native `Vibrator`) and faked in tests.
abstract class VibrationBackend {
  Future<bool> hasVibrator();
  Future<bool> vibrateWaveform({required List<int> pattern, List<int>? amplitudes});
  Future<bool> vibrateOneShot({int durationMs, int amplitude});
  Future<bool> cancelVibration();
}

/// Strength of the touch-feedback fallback (used only when the platform
/// `Vibrator` is unavailable).
enum VibrationStrength { light, medium, heavy }

/// Timed vibration patterns, in the platform's own convention: the first value is
/// the initial delay in milliseconds, then alternating off/on durations.
///
/// They must be *distinguishable by touch alone*, without the user counting
/// milliseconds: two evenly spaced pulses mean "mode confirmed", one pulse means
/// something is nearby, three urgent pulses mean it is right in front of you.
class VibrationPatterns {
  VibrationPatterns._();

  /// Walking mode ON — a calm, even double pulse.
  static const List<int> walkingConfirmed = [0, 70, 90, 70];

  /// A hazard at medium distance — one pulse.
  static const List<int> hazardNear = [0, 90];

  /// A hazard almost on top of the user — three fast, insistent pulses.
  static const List<int> hazardClose = [0, 150, 70, 150, 70, 150];

  /// Settings test — deliberately unlike the two alert shapes so a user who taps
  /// it learns nothing wrong about what a hazard feels like.
  static const List<int> test = [0, 60, 60, 60, 60, 60, 250];

  /// Spoken command acknowledged ("توقف").
  static const List<int> commandAcknowledged = [0, 40];

  /// Number of pulses in a pattern.
  ///
  /// Android's convention is `[delay, on, off, on, …]`, and the trailing "off" is
  /// optional — so the pulse count is half the length whether the pattern ends on
  /// a pulse (`[0,70,90,70]`) or on a pause (`[0,60,60,60,250]`).
  static int pulses(List<int> pattern) => pattern.length ~/ 2;
}

/// Vibration for hazard and confirmation alerts.
///
/// The native `Vibrator` is the primary path *because* it ignores the system's
/// touch-feedback setting — hazard feedback that disappears when a user (or an
/// OEM skin) turns haptics off is not a safety feature. Touch-feedback haptics
/// remain as a fallback for hosts without the channel.
class VibrationService {
  VibrationService({VibrationBackend? backend, void Function(VibrationStrength)? fallback})
      : _backend = backend ?? PlatformBridge(),
        _fallback = fallback ?? _hapticFallback;

  final VibrationBackend _backend;
  final void Function(VibrationStrength) _fallback;

  bool _native = false;
  bool _probed = false;
  int _waves = 0;
  List<int> _lastPattern = const [];

  /// Alerts can be switched off in Settings; the safety default is on.
  bool alertsEnabled = true;

  bool get nativeAvailable => _native;
  int get waveCount => _waves;
  List<int> get lastPattern => _lastPattern;

  static void _hapticFallback(VibrationStrength strength) {
    switch (strength) {
      case VibrationStrength.light:
        unawaited(HapticFeedback.lightImpact());
      case VibrationStrength.medium:
        unawaited(HapticFeedback.mediumImpact());
      case VibrationStrength.heavy:
        // Two heavies stand in for a pattern the canned API cannot express.
        unawaited(HapticFeedback.heavyImpact());
        Future<void>.delayed(const Duration(milliseconds: 120), HapticFeedback.heavyImpact);
    }
  }

  /// Probes for a usable vibrator once, caching the result.
  Future<bool> init() async {
    if (_probed) return _native;
    _probed = true;
    try {
      _native = await _backend.hasVibrator();
    } on Object catch (e) {
      _native = false;
      AppLogger.instance.log('vibration', 'probe failed: $e');
    }
    AppLogger.instance.log(
      'vibration',
      _native ? 'native vibrator ready' : 'no native vibrator — using touch-feedback fallback',
    );
    return _native;
  }

  /// Plays [pattern], falling back to touch feedback when the platform refuses.
  Future<void> wave(
    List<int> pattern, {
    VibrationStrength fallbackStrength = VibrationStrength.light,
  }) async {
    if (!alertsEnabled || pattern.isEmpty) return;
    await init();
    _waves++;
    _lastPattern = pattern;
    if (_native) {
      try {
        final ok = await _backend.vibrateWaveform(pattern: pattern);
        if (ok) {
          AppLogger.instance.log('vibration', 'waveform ${pattern.sublist(1)} (native)');
          return;
        }
        AppLogger.instance.log('vibration', 'platform refused the waveform; using haptics');
        _native = false;
      } on Object catch (e) {
        AppLogger.instance.log('vibration', 'waveform failed: $e — using haptics');
        _native = false;
      }
    }
    _fallback(fallbackStrength);
  }

  /// Walking & Navigation Mode switched ON: an immediate tactile confirmation
  /// that hazard alerts are live, for a user who cannot see the toggle.
  Future<void> confirmWalkingMode() =>
      wave(VibrationPatterns.walkingConfirmed, fallbackStrength: VibrationStrength.medium);

  /// A hazard the vision model flagged in Walking Mode.
  Future<void> hazard(ProximityLevel level) {
    switch (level) {
      case ProximityLevel.close:
        return wave(VibrationPatterns.hazardClose, fallbackStrength: VibrationStrength.heavy);
      case ProximityLevel.near:
        return wave(VibrationPatterns.hazardNear, fallbackStrength: VibrationStrength.medium);
      case ProximityLevel.none:
        return Future<void>.value();
    }
  }

  /// Settings button: let the user feel what the phone can do.
  Future<void> testPulse() async {
    final wasEnabled = alertsEnabled;
    alertsEnabled = true; // the test must work even with alerts switched off
    try {
      await wave(VibrationPatterns.test, fallbackStrength: VibrationStrength.medium);
    } finally {
      alertsEnabled = wasEnabled;
    }
  }

  Future<void> stop() async {
    try {
      await _backend.cancelVibration();
    } on Object catch (e) {
      AppLogger.instance.log('vibration', 'cancel failed: $e');
    }
  }
}
