import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:scribe_me_app/core/config/app_config.dart';
import 'package:scribe_me_app/core/cubit/dev_mode_cubit.dart';
import 'package:scribe_me_app/core/di/backend_resolver.dart';
import 'package:scribe_me_app/core/error/failures.dart';
import 'package:scribe_me_app/core/models/system_models.dart';
import 'package:scribe_me_app/core/services/app_logger.dart';
import 'package:scribe_me_app/core/services/chime_service.dart';
import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/permission_service.dart';
import 'package:scribe_me_app/core/services/platform_bridge.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/frame_grabber.dart';
import 'package:scribe_me_app/core/storage/hive_service.dart';
import 'package:scribe_me_app/core/storage/prefs_service.dart';
import 'package:scribe_me_app/data/mock/mock_backend.dart';
import 'package:scribe_me_app/data/repositories/live_assist_repository.dart';
import 'package:scribe_me_app/feature/live_assist/presentation/cubit/live_assist_cubit.dart';
import 'package:scribe_me_app/core/services/vibration_service.dart';

/// Denies everything, like a user who taps "Don't allow" — or a device whose
/// permission platform channel is absent.
class _DenyingPermissions implements PermissionService {
  const _DenyingPermissions();

  @override
  Future<bool> ensureMicrophone() async => false;
  @override
  Future<bool> ensureCamera() async => false;
  @override
  Future<bool> ensurePhotos() async => false;
  @override
  Future<bool> ensureNotifications() async => false;
  @override
  Future<bool> ensureLocation() async => false;
  @override
  Future<bool> ensureBluetoothForGlasses() async => false;
  @override
  Future<bool> isPermanentlyDenied(Permission permission) async => true;
  @override
  Future<bool> openSettings() async => false;
  @override
  Future<void> require(Permission permission, String message) async =>
      throw PermissionFailure(message, code: 'PERMISSION_DENIED');
}

class _GrantingPermissions implements PermissionService {
  const _GrantingPermissions();

  @override
  Future<bool> ensureMicrophone() async => true;
  @override
  Future<bool> ensureCamera() async => true;
  @override
  Future<bool> ensurePhotos() async => true;
  @override
  Future<bool> ensureNotifications() async => true;
  @override
  Future<bool> ensureLocation() async => true;
  @override
  Future<bool> ensureBluetoothForGlasses() async => true;
  @override
  Future<bool> isPermanentlyDenied(Permission permission) async => false;
  @override
  Future<bool> openSettings() async => true;
  @override
  Future<void> require(Permission permission, String message) async {}
}

/// Same local simulation, but the realtime-token endpoint fails the way an
/// unreachable SFU does — the case that used to leave the button on "connecting".
class _FailingTokenBackend extends MockBackend {
  _FailingTokenBackend(super.hive, super.prefs);

  @override
  Future<LiveKitCredentials> fetchLiveKitToken({
    required String sessionId,
    required bool screenShare,
  }) async =>
      throw const ServerFailure('realtime server unreachable');
}

/// Test scratch lives on D: (project convention: nothing is written to C:).
Directory _scratchRoot() {
  for (final key in const ['TMPDIR', 'TEMP', 'TMP']) {
    final value = Platform.environment[key];
    if (value == null) continue;
    var normalised = value.replaceAll(r'\', '/');
    final msys = RegExp(r'^/([a-zA-Z])/').firstMatch(normalised);
    if (msys != null) {
      normalised = '${msys.group(1)!.toUpperCase()}:${normalised.substring(2)}';
    }
    if (normalised.startsWith(RegExp(r'[D-E]:'))) return Directory(normalised);
  }
  return Directory('D:/hermes/cache/scratch/scribeme_tests');
}

/// Live Assist must survive everything a real phone can throw at it: a denied
/// microphone, a foreground service the OS refuses (no RECORD_AUDIO / no screen
/// capture consent) and an unreachable token backend. In every case the UI has to
/// leave "connecting" — either into the simulated session or into a failure state.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PrefsService prefs;
  late HiveService hive;
  late MockBackend backend;
  late DevModeCubit devMode;
  late BackendResolver resolver;
  late LiveAssistRepository repo;

  setUp(() async {
    final root = _scratchRoot();
    if (!root.existsSync()) root.createSync(recursive: true);
    tempDir = Directory('${root.path}/live_assist_${DateTime.now().microsecondsSinceEpoch}')
      ..createSync(recursive: true);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await PrefsService.create();
    hive = HiveService();
    await hive.init(path: tempDir.path);
    backend = MockBackend(hive, prefs);
    devMode = DevModeCubit(prefs);
    await devMode.setMode(AppMode.mock);
    // dev/prod slots point at the same mock: only the mock slot is exercised.
    resolver = BackendResolver(mock: backend, dev: backend, prod: backend, devMode: devMode);
    repo = LiveAssistRepository(resolver);
  });

  tearDown(() async {
    await Hive.close();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may hold the handle briefly; the scratch root is pruned by the host.
    }
  });

  LiveAssistCubit buildCubit(PermissionService permissions) => LiveAssistCubit(
        repo,
        prefs,
        // A real bridge with no plugins attached: every native call resolves to
        // "unavailable", which is exactly the phone-without-permission case.
        PlatformBridge(),
        TtsService(),
        permissions,
        // No camera in a unit test → the frame grabber stays unattached, so the
        // vision loop is inert and the simulated script still narrates.
        VisionService(),
        FrameGrabber(),
        ChimeService(),
        SpeechService(),
        VibrationService(),
      );

  test('microphone denied + native services refused → live simulated session, not a hang',
      () async {
    final cubit = buildCubit(const _DenyingPermissions());
    addTearDown(cubit.close);

    await cubit.startSession();

    expect(cubit.state.stage, LiveStage.live);
    expect(cubit.state.micOn, isFalse);
    expect(cubit.state.notice, 'live_assist_microphone_unavailable');
    expect(cubit.state.failure, isNull);

    await cubit.endSession();
    expect(cubit.state.stage, LiveStage.ended);
  });

  test('a spoken read command starts the camera by itself', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    // Entering Go Live leaves the session idle until the user presses play. "اقرأ"
    // used to be understood and then dropped by the stage guard, with no camera and
    // no explanation.
    expect(cubit.state.stage, LiveStage.idle);

    await cubit.readCurrentFrame();

    expect(cubit.state.stage, LiveStage.live, reason: 'the camera must start itself');
    await cubit.endSession();
  });

  test('a spoken question starts the camera by itself too', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    await cubit.answerQuestion('فيه ايه قدامي؟');

    expect(cubit.state.stage, LiveStage.live);
    await cubit.endSession();
  });

  test('"اقف" reaches the narration as a pause', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);
    await cubit.startSession();

    await cubit.submitSpokenQuery('اقف');

    expect(cubit.state.narrationPaused, isTrue);
    // And "كمل" brings it back.
    await cubit.submitSpokenQuery('كمل');
    expect(cubit.state.narrationPaused, isFalse);
    await cubit.endSession();
  });

  test('unmuting without the permission keeps the session and re-reports the notice',
      () async {
    final cubit = buildCubit(const _DenyingPermissions());
    addTearDown(cubit.close);

    await cubit.startSession();
    await cubit.toggleMicrophone();

    expect(cubit.state.stage, LiveStage.live);
    expect(cubit.state.micOn, isFalse);
    expect(cubit.state.notice, 'live_assist_microphone_unavailable');
  });

  test('screen share falls back to the simulated stream when the OS refuses the service',
      () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    await cubit.startSession(screenShare: true);

    expect(cubit.state.stage, LiveStage.live);
    expect(cubit.state.screenSharing, isTrue);
    expect(cubit.state.notice, 'live_assist_screen_share_simulated');

    // Turning it off clears the notice again.
    await cubit.toggleScreenShare();
    expect(cubit.state.screenSharing, isFalse);
    expect(cubit.state.notice, isNull);
  });

  test('granted microphone gives a live session with the mic on', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    await cubit.startSession();

    expect(cubit.state.stage, LiveStage.live);
    expect(cubit.state.micOn, isTrue);
    expect(cubit.state.notice, isNull);
  });

  test('unreachable token backend surfaces a failure instead of staying on "connecting"',
      () async {
    final failing = _FailingTokenBackend(hive, prefs);
    final failingRepo = LiveAssistRepository(
      BackendResolver(mock: failing, dev: failing, prod: failing, devMode: devMode),
    );
    final cubit = LiveAssistCubit(
      failingRepo,
      prefs,
      PlatformBridge(),
      TtsService(),
      const _GrantingPermissions(),
      VisionService(),
      FrameGrabber(),
      ChimeService(),
      SpeechService(),
      VibrationService(),
    );
    addTearDown(cubit.close);

    await cubit.startSession().timeout(
          const Duration(seconds: 20),
          onTimeout: () => fail('startSession never completed — the UI would hang'),
        );

    expect(cubit.state.stage, LiveStage.failed);
    expect(cubit.state.failure, isNotNull);
  });

  test('Walking Mode toggles on and off with the Arabic confirmation spoken', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    expect(cubit.state.walkingMode, isFalse);

    await cubit.toggleWalkingMode();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(cubit.state.walkingMode, isTrue);
    // The user is not looking at the screen: the mode must announce itself, in
    // Arabic, through the same speech path as the narration.
    final onLines = AppLogger.instance.lines.where((line) => line.contains('speak[')).toList();
    expect(
      onLines.any((line) => line.contains('شغلتلك وضع المشي')),
      isTrue,
      reason: 'confirmation should be spoken when Walking Mode is enabled: $onLines',
    );
    expect(onLines.last, contains('speak[ar'));

    await cubit.toggleWalkingMode();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(cubit.state.walkingMode, isFalse);
    expect(
      AppLogger.instance.lines.any((line) => line.contains('وقفت وضع المشي')),
      isTrue,
    );
  });

  test('Walking Mode survives a session and does not disturb the session state',
      () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    await cubit.startSession();
    await cubit.toggleWalkingMode();
    expect(cubit.state.walkingMode, isTrue);
    expect(cubit.state.stage, LiveStage.live);

    await cubit.endSession();
    expect(cubit.state.stage, LiveStage.ended);
    // Ending a session must not crash with the faster loop running.
    expect(cubit.state.walkingMode, isTrue);
  });
}
