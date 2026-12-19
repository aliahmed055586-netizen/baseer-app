import 'dart:async';
import 'dart:typed_data';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:scribe_me_app/core/config/app_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scribe_me_app/core/cubit/dev_mode_cubit.dart';
import 'package:scribe_me_app/core/di/backend_resolver.dart';
import 'package:scribe_me_app/core/error/failures.dart';
import 'package:scribe_me_app/core/models/system_models.dart';
import 'package:scribe_me_app/core/services/app_logger.dart';
import 'package:scribe_me_app/core/services/chime_service.dart';
import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/permission_service.dart';
import 'package:scribe_me_app/core/services/platform_bridge.dart';
import 'recording_tts.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/object_search.dart';
import 'package:scribe_me_app/core/services/frame_grabber.dart';
import 'package:scribe_me_app/core/services/scene_monitor.dart';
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

class _SearchVision extends VisionService {
  _SearchVision() : super(geminiKey: 'test-only');
  final received = Completer<String>();
  final response = Completer<ImageRegion?>();
  CancelToken? token;
  int calls = 0;

  @override
  Future<ImageRegion?> locate(Uint8List jpeg, String target, {
    required CancelToken cancelToken, required bool prepared,
  }) {
    token = cancelToken;
    calls++;
    if (!received.isCompleted) received.complete(target);
    return response.future;
  }
}

class _BackupVision extends _SlowVision {
  @override
  bool get hasSceneProvider => true;
  @override
  Future<VisionDescription> localLabels(Uint8List jpeg, {required bool arabic}) async =>
      const VisionDescription(source: VisionSource.onDevice, text: 'ظاهر في الصورة: كرسي.');
}

class _SlowVision extends VisionService {
  final received = Completer<Uint8List>();
  final response = Completer<VisionDescription>();
  CancelToken? token;

  @override
  Future<VisionDescription> describe(Uint8List jpeg, {required bool arabic,
      bool walking = false, bool prepared=false, bool concise=false, CancelToken? cancelToken}) {
    token = cancelToken;
    if (!received.isCompleted) received.complete(jpeg);
    return response.future;
  }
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
/// leave "connecting" — without claiming to see when there is no camera.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PrefsService prefs;
  late HiveService hive;
  late MockBackend backend;
  late BackendResolver resolver;
  late LiveAssistRepository repo;
  late RecordingTts tts;

  setUp(() async {
    tts = RecordingTts();
    final root = _scratchRoot();
    if (!root.existsSync()) root.createSync(recursive: true);
    tempDir = Directory('${root.path}/live_assist_${DateTime.now().microsecondsSinceEpoch}')
      ..createSync(recursive: true);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await PrefsService.create();
    hive = HiveService();
    await hive.init(path: tempDir.path);
    backend = MockBackend(hive, prefs);
    // dev/prod slots point at the same mock: only the mock slot is exercised.
    resolver = BackendResolver(backend);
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

  LiveAssistCubit buildCubit(PermissionService permissions, {FrameGrabber? frames, VisionService? vision}) => LiveAssistCubit(
        repo,
        prefs,
        // A real bridge with no plugins attached: every native call resolves to
        // "unavailable", which is exactly the phone-without-permission case.
        PlatformBridge(),
        tts,
        permissions,
        vision ?? VisionService(geminiKey: 'test-only'),
        frames ?? FrameGrabber(),
        ChimeService(),
        SpeechService(),
        VibrationService(),
      );

  test('spoken description switches cancel automatic uploads until resumed', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);
    expect(cubit.state.descriptionMode, DescriptionMode.concise);
    await cubit.submitSpokenQuery('يا بصير وصف تفاعلي');
    await cubit.startSession();
    expect(cubit.state.narrationPaused, isTrue);
    await cubit.submitSpokenQuery('وصف تفصيلي');
    expect(cubit.state.descriptionMode, DescriptionMode.detailed);
    expect(cubit.state.narrationPaused, isFalse);
    await cubit.submitSpokenQuery('وصف تفاعلي');
    await cubit.resumeNarration();
    expect(cubit.state.descriptionMode, DescriptionMode.concise);
    await cubit.toggleWalkingMode();
    await cubit.submitSpokenQuery('وصف تفاعلي');
    expect(cubit.state.walkingMode, isTrue);
    expect(cubit.state.narrationPaused, isFalse);
  });

  test('walking mode does not claim to be active without vision', () async {
    final cubit = buildCubit(const _GrantingPermissions(),
        vision: VisionService(apiKey: '', geminiKey: ''));
    addTearDown(cubit.close);
    await cubit.toggleWalkingMode();
    expect(cubit.state.walkingMode, isFalse);
    expect(cubit.state.notice, 'walking_unavailable');
  });

  test('stored demo flags cannot change the build environment', () async {
    await prefs.setServerMode('mock');
    await prefs.setDevModeActive(true);
    final mode = DevModeCubit(prefs);
    addTearDown(mode.close);
    expect(mode.state.mode, AppConfig.mode);
    if (!AppConfig.demo) {
      expect(mode.state.active, isFalse);
      expect(mode.unlock(AppConfig.devConsolePin), isFalse);
    }
  });

  test('preview flicker does not restart the unclear audio loop', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);
    await cubit.startSession();
    for (var i = 0; i < 3; i++) {
      cubit.sceneEvent(SceneEvent.obscured);
      await Future<void>.delayed(Duration.zero);
      cubit.sceneEvent(SceneEvent.restored);
    }
    expect(tts.arabic.where((line) => line.contains('الصورة مش واضحة')).length, lessThanOrEqualTo(1));
    expect(cubit.state.notice, isNull);
  });

  test('automatic description can recover locally before a stalled remote reply', () async {
    final frames = FrameGrabber();
    final vision = _BackupVision();
    final cubit = buildCubit(const _GrantingPermissions(), frames: frames, vision: vision);
    addTearDown(cubit.close);
    await cubit.startSession();
    frames.attach(() async => Uint8List.fromList([1, 2, 3]));
    final response = cubit.stream.firstWhere((s) => s.beats.isNotEmpty);
    cubit.cameraReady();
    final result = await response.timeout(const Duration(seconds: 4));
    expect(result.beats.last.source, 'onDevice');
    vision.response.complete(const VisionDescription(source: VisionSource.remote, text: 'late'));
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state.beats.last.text, contains('كرسي'));
  });

  test('generic unclear reply is not treated as a successful description', () async {
    final frames = FrameGrabber();
    final vision = _SlowVision();
    final cubit = buildCubit(const _GrantingPermissions(), frames: frames, vision: vision);
    addTearDown(cubit.close);
    await cubit.startSession();
    frames.attach(() async => Uint8List.fromList([1,2,3]));
    cubit.cameraReady();
    await vision.received.future;
    vision.response.complete(const VisionDescription(source: VisionSource.remote, text: 'الصورة مش واضحة.'));
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state.notice, 'vision_no_labels');
    expect(cubit.state.beats, isEmpty);
    expect(tts.arabic, isNot(contains('الصورة مش واضحة.')));
  });

  test('lost camera produces only an unavailable notice', () async {
    final cubit = buildCubit(const _GrantingPermissions(), frames: FrameGrabber());
    addTearDown(cubit.close);
    await cubit.startSession();
    cubit.cameraUnavailable();
    expect(cubit.state.notice, 'camera_unavailable');
    expect(cubit.state.beats, isEmpty);
  });

  test('ready camera sends its actual frame immediately; pause rejects the late answer', () async {
    final frames = FrameGrabber();
    final vision = _SlowVision();
    final cubit = buildCubit(const _GrantingPermissions(), frames: frames, vision: vision);
    addTearDown(cubit.close);
    await cubit.startSession();
    final photo = Uint8List.fromList([1, 2, 3]);
    frames.attach(() async => photo);
    cubit.cameraReady();
    expect(await vision.received.future.timeout(const Duration(milliseconds: 500)), same(photo));
    await cubit.pauseNarration();
    expect(vision.token!.isCancelled, isTrue);
    vision.response.complete(const VisionDescription(source: VisionSource.remote, text: 'late'));
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state.beats, isEmpty);
  });

  for(final event in [SceneEvent.changed, SceneEvent.obscured]) {
    test('preview $event cancels analysis and drops an old scene', () async {
      final frames = FrameGrabber();
      final vision = _SlowVision();
      final cubit = buildCubit(const _GrantingPermissions(), frames: frames, vision: vision);
      addTearDown(cubit.close);
      await cubit.startSession();
      frames.attach(() async=>Uint8List.fromList([1,2,3]),detail:() async=>null);
      cubit.cameraReady();
      await vision.received.future.timeout(const Duration(milliseconds:500));
      cubit.sceneEvent(event);
      expect(vision.token!.isCancelled,isTrue);
      vision.response.complete(const VisionDescription(source:VisionSource.remote,text:'old'));
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.beats,isEmpty);
      if(event==SceneEvent.obscured) expect(cubit.state.notice,'scene_obscured');
    });
  }

  test('stopping search cancels the request and drops a late match', () async {
    final frames = FrameGrabber();
    final vision = _SearchVision();
    final cubit = buildCubit(const _GrantingPermissions(), frames:frames, vision:vision);
    addTearDown(cubit.close);
    await cubit.submitSpokenQuery('دورلي على الباب');
    expect(cubit.state.searchTarget,'الباب');
    frames.attach(() async => Uint8List.fromList([1]));
    cubit.cameraReady();
    expect(await vision.received.future.timeout(const Duration(seconds:1)), 'الباب');
    await cubit.submitSpokenQuery('توقف');
    expect(vision.token!.isCancelled,isTrue);
    vision.response.complete(ImageRegion.left);
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state.searchTarget,isEmpty);
    expect(cubit.state.narrationPaused,isTrue);
    expect(cubit.state.beats,isEmpty);
  });

  test('search samples two frames then pauses without a generic description', () async {
    final frames = FrameGrabber();
    final vision = _SearchVision();
    final cubit = buildCubit(const _GrantingPermissions(), frames:frames, vision:vision);
    addTearDown(cubit.close);
    await cubit.startSession();
    await cubit.submitSpokenQuery('فين الكرسي؟');
    var captures = 0;
    frames.attach(() async => Uint8List.fromList([++captures]));
    final finished = cubit.stream.firstWhere((s) => s.narrationPaused);
    vision.response.complete(ImageRegion.center);
    cubit.cameraReady();
    final result = await finished.timeout(const Duration(seconds:4));
    expect(captures,2);
    expect(vision.calls,2);
    expect(result.beats.single.source,'find');
    expect(result.searchTarget,isEmpty);
  });

  test('without remote vision, finding cannot open the camera', () async {
    final cubit = buildCubit(const _GrantingPermissions(),
        vision: VisionService(apiKey:'',geminiKey:''));
    addTearDown(cubit.close);
    await cubit.submitSpokenQuery('فين الباب؟');
    expect(cubit.state.isLive,isFalse);
    expect(cubit.state.notice,'find_offline');
  });

  test('concurrent readers share one shot, detached results cannot escape', () async {
    final frames = FrameGrabber();
    final shot = Completer<Uint8List?>();
    var captures = 0;
    frames.attach(() { captures++; return shot.future; });
    final a = frames.grab();
    final b = frames.grab();
    frames.detach();
    frames.attach(() async => Uint8List.fromList([9]));
    shot.complete(Uint8List.fromList([8]));
    expect(await a, isNull);
    expect(await b, isNull);
    expect(captures, 1);
    expect(await frames.grab(), [9]);
  });

  test('ending during startup cannot resurrect the session', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);
    final start = cubit.startSession();
    await cubit.endSession();
    await start;
    expect(cubit.state.stage, LiveStage.ended);
    expect(cubit.state.listening, isFalse);
    expect(cubit.state.beats, isEmpty);
  });

  test('microphone denied does not block camera analysis',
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

  test('unsupported screen share never claims to be streaming',
      () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    await cubit.startSession(screenShare: true);

    expect(cubit.state.stage, LiveStage.live);
    expect(cubit.state.screenSharing, isFalse);
    expect(cubit.state.notice, 'live_feature_unavailable');
    await cubit.toggleScreenShare();
    expect(cubit.state.screenSharing, isFalse);
    expect(cubit.state.notice, 'live_feature_unavailable');
  });

  test('granted microphone gives a live session with the mic on', () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    await cubit.startSession();

    expect(cubit.state.stage, LiveStage.live);
    expect(cubit.state.micOn, isTrue);
    expect(cubit.state.notice, isNull);
  });

  test('phone camera does not require a LiveKit token',
      () async {
    final failing = _FailingTokenBackend(hive, prefs);
    final failingRepo = LiveAssistRepository(
      BackendResolver(failing),
    );
    final cubit = LiveAssistCubit(
      failingRepo,
      prefs,
      PlatformBridge(),
      tts,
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

    expect(cubit.state.stage, LiveStage.live);
    expect(cubit.state.failure, isNull);
    expect(cubit.state.beats, isEmpty);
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
    expect(cubit.state.isLive, isTrue);
    expect(tts.arabic.single, contains('شغلتلك وضع المشي'));

    await cubit.toggleWalkingMode();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(cubit.state.walkingMode, isFalse);
    expect(tts.arabic.last, contains('وقفت وضع المشي'));
  });

  test('Walking Mode resumes a paused session and resets on end',
      () async {
    final cubit = buildCubit(const _GrantingPermissions());
    addTearDown(cubit.close);

    await cubit.startSession();
    await cubit.pauseNarration();
    await cubit.toggleWalkingMode();
    expect(cubit.state.narrationPaused, isFalse);
    expect(cubit.state.walkingMode, isTrue);
    expect(cubit.state.stage, LiveStage.live);

    await cubit.endSession();
    expect(cubit.state.stage, LiveStage.ended);
    expect(cubit.state.walkingMode, isFalse);
  });
}
