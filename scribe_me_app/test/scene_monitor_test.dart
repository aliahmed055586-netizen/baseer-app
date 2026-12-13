import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/scene_monitor.dart';
import 'package:scribe_me_app/core/services/frame_grabber.dart';

void main() {
  late SceneMonitor monitor;
  setUp(() => monitor = SceneMonitor());
  SceneEvent probe(int light, {int angle = 0}) {
    // Row padding and a non-unit pixel stride should never be read as luma.
    final plane = Uint8List(30 * 8);
    for (int y = 0; y < 8; y++) {
      for (int x = 0; x < 12; x++) {
        plane[y * 30 + x * 2] = light;
      }
    }
    return monitor.inspect(plane, 12, 8, 30, 2, angle);
  }

  test('dark or washed out preview blocks until a usable sample', () {
    expect(probe(16), SceneEvent.obscured);
    expect(monitor.obscured, isTrue);
    expect(probe(235), SceneEvent.unchanged);
    expect(probe(88), SceneEvent.restored);
    expect(monitor.obscured, isFalse);
    expect(probe(240), SceneEvent.obscured);
  });
  test('a brief fluctuation does not replace a scene', () {
    expect(probe(80), SceneEvent.unchanged);
    expect(probe(185), SceneEvent.unchanged);
    expect(probe(79), SceneEvent.unchanged);
    expect(probe(172), SceneEvent.unchanged);
    expect(probe(175), SceneEvent.changed);
    expect(probe(174), SceneEvent.unchanged);
    expect(probe(174, angle: 90), SceneEvent.changed);
  });
  test('truncated buffers fail closed', () {
    expect(
      () => monitor.inspect(Uint8List(80), 12, 8, 12, 1, 0),
      throwsFormatException,
    );
  });
  test('OCR waits for a separate detailed buffer', () async {
    final grabber = FrameGrabber();
    grabber.attach(
      () async => Uint8List.fromList([1]),
      detail: () async => Uint8List.fromList([2]),
    );
    final scene = grabber.grab();
    final ocr = grabber.grabDetail();
    expect(await scene, [1]);
    expect(await ocr, [2]);
    grabber.detach();
    expect(await grabber.grabDetail(), isNull);
  });
}
