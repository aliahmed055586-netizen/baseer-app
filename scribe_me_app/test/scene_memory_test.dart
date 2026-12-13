import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/scene_memory.dart';

void main() {
  late SceneMemory memory;
  setUp(() => memory = SceneMemory());
  String? hear(
    String text,
    int time, {
    String scope = 'rear/ar/remote/none',
    bool urgent = false,
    bool walking = false,
  }) {
    final update = memory.observe(
      text,
      nowMs: time,
      scope: scope,
      urgent: urgent,
      walking: walking,
    );
    if (update != null) memory.complete(update, true);
    return update?.line;
  }

  test(
    'Egyptian lead-ins, punctuation and diacritics do not restart narration',
    () {
      expect(hear('أنا شايف قُدّامك باب.', 0), 'أنا شايف قُدّامك باب.');
      expect(hear('قصادك فيه باب!', 1500), isNull);
      expect(hear('أمامك باب', 3000), isNull);
      expect(hear('على يمينك باب.', 4500), 'على يمينك باب.');
      expect(hear('على شمالك باب.', 6000), 'على شمالك باب.');
    },
  );
  test(
    'only an independent new or changed sentence is read; ordering is immaterial',
    () {
      hear('قدامك باب.', 0);
      expect(hear('قدامك باب. على يمينك كرسي.', 1500), 'على يمينك كرسي.');
      expect(hear('على يمينك كرسي. قصادك باب.', 3000), isNull);
      expect(hear('على شمالك كرسي. قصادك باب.', 4500), 'على شمالك كرسي.');
      expect(
        hear('أمامك باب.', 6000),
        'أمامك باب.',
        reason: 'Never claim the chair disappeared',
      );
    },
  );
  test(
    'avoid dropping negation, uncertainty, numbers, movement or context',
    () {
      for (final line in [
        'جنبه كرسي.',
        'فيه شخص وراه.',
        'مفيش كرسي.',
        'فيه ٢ كرسي.',
        'فيه شخص بيقرب.',
        'ممكن فيه كرسي.',
        'فيه سلم.',
      ]) {
        memory.clear();
        hear('قدامك باب.', 0);
        final full = 'قدامك باب. $line';
        expect(hear(full, 1500), full);
      }
    },
  );
  test('location swaps keep object bindings even with the same words', () {
    hear('على يمينك كرسي. على شمالك باب.', 0);
    const swapped = 'على يمينك باب. على شمالك كرسي.';
    expect(hear(swapped, 1000), swapped);
  });
  test('reminders depend on announcement time, not the last frame', () {
    const line = 'قدامك باب. على يمينك كرسي.';
    String? warning(int ms, String level) =>
        hear(line, ms, scope: level, urgent: true, walking: true);
    expect(warning(0, 'near'), line);
    expect(warning(900, 'near'), isNull);
    expect(warning(1800, 'close'), line);
    expect(warning(7799, 'close'), isNull);
    expect(warning(7800, 'close'), line);
    expect(hear(line, 8000, scope: 'close', walking: true), line);
  });
  test(
    'continuous observations stay quiet but a gap, new source or reset speaks again',
    () {
      const line = 'فيه كرسي.';
      hear(line, 0);
      expect(hear(line, 9000), isNull);
      expect(hear(line, 18000), isNull);
      expect(hear(line, 28000), line);
      expect(hear(line, 29000, scope: 'device'), line);
      memory.clear();
      expect(hear(line, 30000, scope: 'device'), line);
    },
  );
  test(
    'unheard context cannot shorten the next update; late failure is ignored',
    () {
      SceneUpdate? pending(String text, int time) => memory.observe(
        text,
        nowMs: time,
        scope: 'rear/ar/remote/none',
        urgent: false,
        walking: false,
      );
      final old = pending('قدامك باب.', 0)!;
      const changed = 'قدامك باب. فيه كرسي.';
      final current = pending(changed, 1500)!;
      expect(current.line, changed);
      memory.complete(old, false);
      expect(pending(changed, 2000), isNull);
      memory.complete(current, false);
      expect(hear(changed, 3000), changed);
    },
  );
}
