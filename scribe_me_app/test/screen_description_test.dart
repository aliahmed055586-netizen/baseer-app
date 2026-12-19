import 'dart:async';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/screen_description.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'recording_tts.dart';

class _ScreenVision extends VisionService {
  final reply = Completer<VisionDescription>();
  CancelToken? active;
  @override
  Future<VisionDescription> describeScreen(Uint8List jpeg, CancelToken token) {
    active = token;
    return reply.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _ScreenVision vision;
  late RecordingTts voice;
  late ScreenDescription session;
  final frame = MethodCall('frame', Uint8List.fromList([1,2,3]));
  var signedIn = true;
  setUp(() {
    signedIn = true;
    messenger.setMockMethodCallHandler(ScreenDescription.channel, (_) async => true);
    vision = _ScreenVision();
    voice = RecordingTts();
    session = ScreenDescription(vision, voice, () => signedIn);
  });
  tearDown(() {
    session.dispose();
    messenger.setMockMethodCallHandler(ScreenDescription.channel, null);
  });
  test('requires disclosure and matching projection approval', () async {
    expect(await session.handle(frame), false);
    await session.request(automatic: false);
    expect(await session.handle(frame), false);
    await session.handle(const MethodCall('started', true));
    expect(session.value, ScreenSession.off);
    expect(vision.active, isNull);
  });
  test('manual describes one frame, rejects another after logout', () async {
    await session.request(automatic: false);
    await session.handle(const MethodCall('started', false));
    expect(session.value, ScreenSession.manual);
    vision.reply.complete(const VisionDescription(source: VisionSource.remote, text: 'زر البحث فوق'));
    expect(await session.handle(frame), true);
    expect(voice.arabic, ['زر البحث فوق']);
    signedIn = false;
    expect(await session.handle(frame), false);
  });
  test('stop cancels pending upload and ignores late automatic response', () async {
    await session.request(automatic: true);
    await session.handle(const MethodCall('started', true));
    final pending = session.handle(frame);
    expect(await session.handle(frame), false);
    await session.handle(const MethodCall('ended', false));
    expect(vision.active?.isCancelled, true);
    vision.reply.complete(const VisionDescription(source: VisionSource.remote, text: 'رد قديم'));
    expect(await pending, false);
    expect(voice.arabic, isEmpty);
  });
  test('returning to Baseer rejects the old frame without renewing consent', () async {
    await session.request(automatic: false);
    await session.handle(const MethodCall('started', false));
    final pending = session.handle(frame);
    await session.handle(const MethodCall('hostVisible'));
    expect(vision.active?.isCancelled, true);
    vision.reply.complete(const VisionDescription(source: VisionSource.remote, text: 'وصف قديم'));
    expect(await pending, false);
    expect(session.value, ScreenSession.manual);
    expect(voice.arabic, isEmpty);
  });
  test('does not speak private screen sentinel', () async {
    await session.request(automatic: true);
    await session.handle(const MethodCall('started', true));
    vision.reply.complete(const VisionDescription(source: VisionSource.remote, text: 'PRIVATE'));
    expect(await session.handle(frame), false);
    expect(voice.arabic, isEmpty);
  });
}
