import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/object_search.dart';

void main() {
  test('Egyptian, wake-word, polite and English requests keep the target', () {
    for (final phrase in [
      'فين الكرسي؟',
      'يا بصير دورلي على الكرسي',
      'دور لي علي الكرسي لو سمحت',
      'ممكن تبحث عن الكرسي',
      'ابحث عن الكرسي',
    ]) {
      expect(ObjectSearch.requestedTarget(phrase), 'الكرسي', reason: phrase);
    }
    expect(
      ObjectSearch.requestedTarget('دورلي على الباب الأحمر'),
      'الباب الاحمر',
    );
    expect(ObjectSearch.requestedTarget('Where is my phone?'), 'my phone');
    expect(ObjectSearch.cancelRequested('يا بصير إلغي البحث'), isTrue);
  });
  test(
    'stops, incomplete commands, app controls and open questions are not targets',
    () {
      for (final phrase in [
        'توقف دورلي على الكرسي',
        'فين',
        'دورلي على',
        'فين الإعدادات؟',
        'فين أقرب محطة',
        'أنا فين؟',
        'إيه اللي قدامي؟',
        'اقرأ النص',
      ]) {
        expect(ObjectSearch.requestedTarget(phrase), isNull, reason: phrase);
      }
      expect(ObjectSearch.validTarget('chair\nRIGHT'), isFalse);
      expect(ObjectSearch.validTarget('a b c d e f'), isFalse);
    },
  );
  test(
    'only strict region tokens are accepted, never speech or directions',
    () {
      expect(ObjectSearch.parse(' left\n'), ImageRegion.left);
      expect(ObjectSearch.parse('CENTER'), ImageRegion.center);
      expect(ObjectSearch.parse('RIGHT'), ImageRegion.right);
      expect(ObjectSearch.parse('UNKNOWN'), ImageRegion.unknown);
      for (final text in [
        null,
        '',
        'RIGHT.',
        'left or right',
        'LEFT\nmove now',
        'الطريق آمن',
      ]) {
        expect(ObjectSearch.parse(text), isNull);
      }
    },
  );
  test('two fresh consecutive observations must agree', () {
    final search = ObjectSearch('chair');
    expect(search.observe(ImageRegion.left, 0), isNull);
    expect(search.observe(ImageRegion.right, 1500), isNull);
    expect(search.observe(ImageRegion.unknown, 3000), isNull);
    expect(search.observe(ImageRegion.right, 4500), isNull);
    expect(search.observe(ImageRegion.right, 6000), ImageRegion.right);
    search.resetCandidate();
    expect(search.observe(ImageRegion.right, 7500), isNull);
    expect(search.observe(ImageRegion.right, 7500), isNull);
    expect(search.observe(ImageRegion.right, 13500), isNull);
  });
}
