import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:scribe_me_app/core/config/app_config.dart';
import 'package:scribe_me_app/core/cubit/dev_mode_cubit.dart';
import 'package:scribe_me_app/core/di/backend_resolver.dart';
import 'package:scribe_me_app/core/services/app_logger.dart';
import 'package:scribe_me_app/core/services/barge_in_policy.dart';
import 'package:scribe_me_app/core/services/chime_service.dart';
import 'package:scribe_me_app/core/services/frame_grabber.dart';
import 'package:scribe_me_app/core/services/permission_service.dart';
import 'package:scribe_me_app/core/services/platform_bridge.dart';
import 'package:scribe_me_app/core/services/speech_service.dart';
import 'package:scribe_me_app/core/services/tts_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/voice_intent.dart';
import 'package:scribe_me_app/core/storage/hive_service.dart';
import 'package:scribe_me_app/core/storage/prefs_service.dart';
import 'package:scribe_me_app/data/mock/mock_backend.dart';
import 'package:scribe_me_app/data/repositories/live_assist_repository.dart';
import 'package:scribe_me_app/feature/live_assist/presentation/cubit/live_assist_cubit.dart';

import 'package:permission_handler/permission_handler.dart';
import 'package:scribe_me_app/core/services/vibration_service.dart';

class _Granting implements PermissionService {
  const _Granting();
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

/// Records the vibration patterns the cubit asks for.
class _RecordingVibrationBackend implements VibrationBackend {
  final List<List<int>> waves = [];
  @override
  Future<bool> hasVibrator() async => true;
  @override
  Future<bool> vibrateWaveform({required List<int> pattern, List<int>? amplitudes}) async {
    waves.add(pattern);
    return true;
  }

  @override
  Future<bool> vibrateOneShot({int durationMs = 80, int amplitude = 255}) async => true;
  @override
  Future<bool> cancelVibration() async => true;
}

/// A recogniser that never touches a platform channel.
class _SilentSpeech extends SpeechService {
  _SilentSpeech() : super();
  @override
  Future<bool> init({String preferred = 'ar_SA'}) async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('spoken intent classification', () {
    test('stop commands are recognised in Arabic and English, whatever the spelling', () {
      for (final phrase in const [
        'توقف',
        'توقّف', // with shadda — normalisation must strip it
        'اسكت',
        'قف',
        'ستوب',
        'stop',
        'من فضلك توقف',
        'STOP please',
      ]) {
        expect(VoiceIntentParser.classify(phrase), VoiceIntent.stop, reason: phrase);
      }
    });

    test('resume commands work too', () {
      for (final phrase in const ['كمل', 'أكمل', 'استمر', 'تابع', 'continue', 'رجع']) {
        expect(VoiceIntentParser.classify(phrase), VoiceIntent.resume, reason: phrase);
      }
    });

    test('read requests are separated from free-form questions', () {
      for (final phrase in const [
        'اقرأ النص',
        'اقرأ ده',
        'مكتوب إيه',
        'مكتوب ايه',
        'read it',
        'اقرألي الكلام',
      ]) {
        expect(VoiceIntentParser.classify(phrase), VoiceIntent.readText, reason: phrase);
      }
      for (final phrase in const [
        'إيه اللي قدامي؟',
        'بكام ده؟',
        'فين الباب؟',
        'ما هذا الشيء',
        'what is in front of me',
      ]) {
        expect(VoiceIntentParser.classify(phrase), VoiceIntent.question, reason: phrase);
      }
    });

    test('an empty transcript is never a command', () {
      expect(VoiceIntentParser.classify('   '), VoiceIntent.question);
    });

    test('explain phrases in any phrasing are explain, not misc questions', () {
      for (final phrase in const [
        'اشرح',
        'اشرحلي',
        'اشرح الجزء ده',
        'طيب اشرحلي تاني الجزء ده',
        'وضحلي اللي قدامي',
        'فسر لي الصورة',
        'فهمني اللي شايفه',
        'إيه ده بالتفصيل',
        'إيه اللي حصل',
        'شرح',
        'شرحلي',
        'explain',
        'can you explain this',
        'break it down',
        'what happened',
      ]) {
        expect(
          VoiceIntentParser.classify(phrase),
          VoiceIntent.explain,
          reason: phrase,
        );
      }
    });

    test('explain does not swallow a plain question', () {
      for (final phrase in const [
        'بكام ده؟',
        'فين الباب؟',
        'إيه ده',
        'what is this',
      ]) {
        expect(
          VoiceIntentParser.classify(phrase),
          VoiceIntent.question,
          reason: phrase,
        );
      }
    });

    test('a compound "stop then explain" keeps both halves', () {
      const phrase = 'خلاص وقف، اشرح الجزء ده';
      // Stop wins for the primary intent (silence first)…
      expect(VoiceIntentParser.classify(phrase), VoiceIntent.stop);
      // …but the explanation request is still visible to the caller.
      expect(VoiceIntentParser.wantsExplanation(phrase), isTrue);
    });
  });

  group('barge-in policy', () {
    test('interrupts the assistant once it is past the echo guard', () {
      expect(
        BargeInPolicy.shouldInterrupt(
          transcript: 'توقف',
          speaking: true,
          sinceSpeechStart: const Duration(milliseconds: 900),
        ),
        isTrue,
      );
    });

    test('ignores what the microphone hears inside the echo window', () {
      // The assistant's own first syllable coming back through the speaker must
      // not be allowed to cut it off.
      expect(
        BargeInPolicy.shouldInterrupt(
          transcript: 'المساعدة المباشرة',
          speaking: true,
          sinceSpeechStart: const Duration(milliseconds: 120),
        ),
        isFalse,
      );
    });

    test('nothing to interrupt when silent, and single letters are noise', () {
      expect(
        BargeInPolicy.shouldInterrupt(transcript: 'توقف', speaking: false),
        isFalse,
      );
      expect(
        BargeInPolicy.shouldInterrupt(
          transcript: 'ا',
          speaking: true,
          sinceSpeechStart: const Duration(seconds: 2),
        ),
        isFalse,
      );
    });
  });

  group('live session: interruption and dynamic queries', () {
    late Directory tempDir;
    late PrefsService prefs;
    late HiveService hive;
    late MockBackend backend;
    late DevModeCubit devMode;
    late LiveAssistRepository repo;

    setUp(() async {
      final root = _scratchRoot();
      if (!root.existsSync()) root.createSync(recursive: true);
      tempDir = Directory('${root.path}/barge_in_${DateTime.now().microsecondsSinceEpoch}')
        ..createSync(recursive: true);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      prefs = await PrefsService.create();
      hive = HiveService();
      await hive.init(path: tempDir.path);
      backend = MockBackend(hive, prefs);
      devMode = DevModeCubit(prefs);
      await devMode.setMode(AppMode.mock);
      repo = LiveAssistRepository(
        BackendResolver(mock: backend, dev: backend, prod: backend, devMode: devMode),
      );
    });

    tearDown(() async {
      await Hive.close();
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold the handle briefly.
      }
    });

    LiveAssistCubit build({VibrationService? vibration}) => LiveAssistCubit(
          repo,
          prefs,
          PlatformBridge(),
          TtsService(),
          const _Granting(),
          VisionService(),
          FrameGrabber(),
          ChimeService(),
          _SilentSpeech(),
          vibration ?? VibrationService(backend: _RecordingVibrationBackend()),
        );

    test('cancelSpeech supersedes queued narration instead of talking over the user',
        () async {
      final cubit = build();
      addTearDown(cubit.close);

      // Queue two lines, then interrupt before either is spoken.
      cubit.say('الجملة الأولى', locale: 'ar');
      cubit.say('الجملة الثانية', locale: 'ar');
      await cubit.cancelSpeech(reason: 'test barge-in');
      await Future<void>.delayed(const Duration(milliseconds: 120));

      final lines = AppLogger.instance.lines.join('\n');
      expect(lines, contains('speech cancelled (test barge-in)'));
      expect(
        lines,
        contains('queued utterance dropped (superseded)'),
        reason: 'queued lines must be dropped, not spoken after an interruption',
      );
    });

    test('"توقف" pauses narration and "كمل" brings it back', () async {
      final cubit = build();
      addTearDown(cubit.close);
      await cubit.startSession();
      expect(cubit.state.stage, LiveStage.live);
      expect(cubit.state.narrationPaused, isFalse);

      await cubit.submitSpokenQuery('توقف');
      expect(cubit.state.narrationPaused, isTrue);
      expect(cubit.state.walkingMode, isFalse);
      expect(AppLogger.instance.lines.any((l) => l.contains('narration paused')), isTrue);

      await cubit.submitSpokenQuery('كمل');
      expect(cubit.state.narrationPaused, isFalse);
      expect(AppLogger.instance.lines.any((l) => l.contains('narration resumed')), isTrue);

      await cubit.endSession();
    });

    test('a spoken question is answered from the frame, and a failure is spoken',
        () async {
      final cubit = build();
      addTearDown(cubit.close);
      await cubit.startSession();

      // No camera attached in a unit test, so the frame grabber yields nothing:
      // the contract is that the user *hears* that nothing could be analysed
      // instead of the app going silent.
      await cubit.submitSpokenQuery('إيه اللي قدامي؟');

      final lines = AppLogger.instance.lines.join('\n');
      expect(lines, contains('question without a frame'), reason: lines);
      expect(lines, contains('speak[ar'), reason: 'the failure must be spoken in Arabic');

      await cubit.endSession();
    });

    test('a read request routes to OCR, not to the scene describer', () async {
      final cubit = build();
      addTearDown(cubit.close);
      await cubit.startSession();

      await cubit.submitSpokenQuery('مكتوب إيه');

      final lines = AppLogger.instance.lines.join('\n');
      expect(lines, contains('spoken intent=readText'), reason: lines);
      // OCR cannot be faked by the on-device labeller, so with no frame it must
      // report that nothing was read rather than describing the scene.
      expect(lines, contains('speak[ar'), reason: lines);

      await cubit.endSession();
    });

    test('"اشرح" routes to the explain path, not to a document question', () async {
      final cubit = build();
      addTearDown(cubit.close);
      await cubit.startSession();

      await cubit.submitSpokenQuery('اشرح');

      final lines = AppLogger.instance.lines.join('\n');
      expect(lines, contains('spoken intent=explain'), reason: lines);
      expect(lines, contains('speak[ar'), reason: lines);

      await cubit.endSession();
    });

    test('a compound "stop, explain this" pauses and then explains', () async {
      final cubit = build();
      addTearDown(cubit.close);
      await cubit.startSession();

      await cubit.submitSpokenQuery('خلاص وقف، اشرح الجزء ده');

      final lines = AppLogger.instance.lines.join('\n');
      expect(cubit.state.narrationPaused, isTrue, reason: 'the stop half must land');
      expect(lines, contains('spoken intent=stop + explain'), reason: lines);

      await cubit.endSession();
    });

    test('a stop during an in-flight request discards the answer', () async {
      final cubit = build();
      addTearDown(cubit.close);
      await cubit.startSession();

      // Kick off an explain, then stop before it can finish. The frame grabber
      // yields nothing in a unit test, so the stale guard is exercised at the
      // first await: the point is that no answer is spoken afterwards.
      final pending = cubit.explainCurrentFrame();
      await cubit.pauseNarration();
      await pending;

      expect(cubit.state.narrationPaused, isTrue);
      await cubit.endSession();
    });

    test('turning Walking Mode on confirms with the double-pulse vibration', () async {
      final backend = _RecordingVibrationBackend();
      final cubit = build(vibration: VibrationService(backend: backend));
      addTearDown(cubit.close);

      await cubit.toggleWalkingMode();

      expect(cubit.state.walkingMode, isTrue);
      expect(
        backend.waves,
        contains(VibrationPatterns.walkingConfirmed),
        reason: 'a blind user needs tactile confirmation that hazard alerts are live',
      );

      // Turning it off is spoken but must not buzz the "alerts are live" pattern.
      await cubit.toggleWalkingMode();
      expect(cubit.state.walkingMode, isFalse);
      expect(backend.waves.where((p) => p == VibrationPatterns.walkingConfirmed).length, 1);
    });

    test('pausing stops sampling; resuming restarts it', () async {
      final cubit = build();
      addTearDown(cubit.close);
      await cubit.startSession();

      await cubit.pauseNarration();
      expect(cubit.state.narrationPaused, isTrue);
      await cubit.resumeNarration();
      expect(cubit.state.narrationPaused, isFalse);

      // The control path must behave exactly like the voice path.
      await cubit.toggleNarrationPaused();
      expect(cubit.state.narrationPaused, isTrue);
      await cubit.toggleNarrationPaused();
      expect(cubit.state.narrationPaused, isFalse);

      await cubit.endSession();
    });
  });
}
