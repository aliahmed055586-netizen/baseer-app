import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/vibration_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';

/// Records what the service asked the platform to do, and can pretend to be a
/// device with no vibrator, a device that refuses, or a broken one.
class _RecordingBackend implements VibrationBackend {
  _RecordingBackend({
    this.available = true,
    this.accepts = true,
    this.throwOnWave = false,
    this.throwOnProbe = false,
  });

  final bool available;
  final bool accepts;
  final bool throwOnWave;
  final bool throwOnProbe;

  final List<List<int>> waves = [];
  int oneShots = 0;
  int cancels = 0;

  @override
  Future<bool> hasVibrator() async {
    if (throwOnProbe) throw StateError('no vibrator service');
    return available;
  }

  @override
  Future<bool> vibrateWaveform({required List<int> pattern, List<int>? amplitudes}) async {
    if (throwOnWave) throw StateError('vibrator died mid-pattern');
    if (!available) return false;
    waves.add(pattern);
    return accepts;
  }

  @override
  Future<bool> vibrateOneShot({int durationMs = 80, int amplitude = 255}) async {
    oneShots++;
    return accepts;
  }

  @override
  Future<bool> cancelVibration() async {
    cancels++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('vibration patterns are distinguishable by touch', () {
    test('each alert has a distinct pulse count', () {
      expect(VibrationPatterns.pulses(VibrationPatterns.walkingConfirmed), 2);
      expect(VibrationPatterns.pulses(VibrationPatterns.hazardNear), 1);
      expect(VibrationPatterns.pulses(VibrationPatterns.hazardClose), 3);
    });

    test('a close hazard is longer and more insistent than a near one', () {
      int totalMs(List<int> p) => p.fold(0, (sum, v) => sum + v);
      expect(totalMs(VibrationPatterns.hazardClose),
          greaterThan(totalMs(VibrationPatterns.hazardNear)));
    });

    test('the settings test cannot be mistaken for an alert', () {
      expect(VibrationPatterns.test, isNot(equals(VibrationPatterns.walkingConfirmed)));
      expect(VibrationPatterns.test, isNot(equals(VibrationPatterns.hazardClose)));
      expect(VibrationPatterns.test, isNot(equals(VibrationPatterns.hazardNear)));
    });

    test('patterns start with a delay, and the count matches the intent', () {
      for (final pattern in const [
        VibrationPatterns.walkingConfirmed,
        VibrationPatterns.hazardNear,
        VibrationPatterns.hazardClose,
        VibrationPatterns.test,
      ]) {
        // Android treats the first entry as "wait before buzzing", so a leading 0
        // means "start immediately" and every later entry alternates on/off.
        expect(pattern.first, 0, reason: '$pattern must fire without a delay');
        expect(VibrationPatterns.pulses(pattern), greaterThanOrEqualTo(1));
      }
    });
  });

  group('native vibrator is the primary path', () {
    test('walking-mode confirmation is one native waveform, no touch fallback', () async {
      final backend = _RecordingBackend();
      final strengths = <VibrationStrength>[];
      final service = VibrationService(backend: backend, fallback: strengths.add);

      await service.confirmWalkingMode();

      expect(backend.waves.single, VibrationPatterns.walkingConfirmed);
      expect(strengths, isEmpty, reason: 'the native path was available and worked');
      expect(service.nativeAvailable, isTrue);
    });

    test('the gesture works even with haptics switched off at the system level', () async {
      // The whole point: a hazard a blind user cannot feel is not an alert, so the
      // native Vibrator is used rather than touch-feedback haptics.
      final backend = _RecordingBackend();
      final service = VibrationService(backend: backend, fallback: (_) {});
      await service.hazard(ProximityLevel.close);
      expect(backend.waves.single, VibrationPatterns.hazardClose);
    });
  });

  group('touch-feedback fallback only when the platform cannot vibrate', () {
    test('no vibrator on the device', () async {
      final strengths = <VibrationStrength>[];
      final service = VibrationService(
        backend: _RecordingBackend(available: false),
        fallback: strengths.add,
      );

      await service.confirmWalkingMode();

      expect(strengths, [VibrationStrength.medium]);
      expect(service.nativeAvailable, isFalse);
    });

    test('platform refuses the pattern', () async {
      final strengths = <VibrationStrength>[];
      final service = VibrationService(
        backend: _RecordingBackend(accepts: false),
        fallback: strengths.add,
      );

      await service.hazard(ProximityLevel.close);

      expect(strengths, [VibrationStrength.heavy]);
    });

    test('a broken vibrator never escapes as an exception', () async {
      final strengths = <VibrationStrength>[];
      final service = VibrationService(
        backend: _RecordingBackend(throwOnWave: true),
        fallback: strengths.add,
      );

      await expectLater(service.hazard(ProximityLevel.near), completes);
      expect(strengths, [VibrationStrength.medium]);
    });

    test('a probe that throws is treated as "no vibrator"', () async {
      final strengths = <VibrationStrength>[];
      final service = VibrationService(
        backend: _RecordingBackend(throwOnProbe: true),
        fallback: strengths.add,
      );

      expect(await service.init(), isFalse);
      await service.confirmWalkingMode();
      expect(strengths, [VibrationStrength.medium]);
    });
  });

  group('hazard mapping and the settings switch', () {
    test('close → three pulses, near → one, none → silence', () async {
      final backend = _RecordingBackend();
      final service = VibrationService(backend: backend, fallback: (_) {});

      await service.hazard(ProximityLevel.close);
      await service.hazard(ProximityLevel.near);
      await service.hazard(ProximityLevel.none);

      expect(backend.waves, [VibrationPatterns.hazardClose, VibrationPatterns.hazardNear]);
    });

    test('switching alerts off silences everything', () async {
      final backend = _RecordingBackend();
      final strengths = <VibrationStrength>[];
      final service = VibrationService(backend: backend, fallback: strengths.add)
        ..alertsEnabled = false;

      await service.confirmWalkingMode();
      await service.hazard(ProximityLevel.close);

      expect(backend.waves, isEmpty);
      expect(strengths, isEmpty);
    });

    test('the settings test button works even with alerts switched off, and does not flip it',
        () async {
      final backend = _RecordingBackend();
      final service = VibrationService(backend: backend, fallback: (_) {})
        ..alertsEnabled = false;

      await service.testPulse();

      expect(backend.waves.single, VibrationPatterns.test);
      expect(service.alertsEnabled, isFalse, reason: 'a test must not silently re-enable alerts');
    });

    test('stop() cancels an in-flight pattern', () async {
      final backend = _RecordingBackend();
      final service = VibrationService(backend: backend, fallback: (_) {});
      await service.stop();
      expect(backend.cancels, 1);
    });
  });
}
