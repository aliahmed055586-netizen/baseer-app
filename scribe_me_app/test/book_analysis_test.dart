import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/book_analysis.dart';
import 'package:scribe_me_app/core/services/document_extraction_service.dart';
import 'package:scribe_me_app/core/services/pdf_raster_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/voice/voice_command.dart';

void main() {
  test('numeric jumps use physical page numbers without needing AI', () {
    for (final item in {
      'يا بصير روح صفحة ٢٥': 25,
      'الصفحة رقم 130': 130,
      'افتح الصفحة العاشرة': 10,
      'آخر صفحة': -1,
      'go to page 504': 504,
    }.entries) {
      expect(AppVoiceParser.pageNumber(item.key), item.value);
      expect(AppVoiceParser.parse(item.key).type, VoiceCommandType.read);
    }
    expect(AppVoiceParser.pageNumber('ايه موضوع صفحة 20؟'), isNull);
    expect(
      AppVoiceParser.parse('الصفحة التالية').type,
      VoiceCommandType.nextPage,
    );
    expect(AppVoiceParser.prepareBook('جهّز الكتاب كامل'), isTrue);
  });
  test(
    'chunks preserve every character including split-surrogate boundaries',
    () {
      const text = 'abc📚xyz\nملخص\nآخر صفحة';
      final parts = BookAnalysis.chunks(text, size: 4).toList();
      expect(parts.first, 'abc');
      expect(parts.every((part) => part.length <= 4), isTrue);
      expect(parts.join(), text);
    },
  );
  test('the final page survives map and reduce', () async {
    final input = '${List.filled(65000, 'x').join()}\n[صفحة ٢٠٠] تاريخ التوقيع';
    var calls = 0;
    final result = await BookAnalysis.run(
      input,
      task: 'التاريخ؟',
      request: (prompt) async {
        calls++;
        expect(prompt.length, lessThan(50000));
        if (calls <= 3)
          return prompt.contains('تاريخ التوقيع')
              ? 'الدليل في صفحة ٢٠٠'
              : 'لا يوجد';
        expect(prompt, contains('الدليل في صفحة ٢٠٠'));
        return 'تم';
      },
    );
    expect(result, 'تم');
    expect(calls, 4);
  });
  test(
    'a failed or cancelled part never turns into a complete summary',
    () async {
      final text = List.filled(65000, 'a').join();
      var calls = 0;
      expect(
        await BookAnalysis.run(
          text,
          task: 'summary',
          request: (_) async => ++calls == 2 ? null : 'note',
        ),
        isNull,
      );
      expect(calls, 2);
      var stop = false;
      expect(
        await BookAnalysis.run(
          text,
          task: 'summary',
          cancelled: () => stop,
          request: (_) async {
            stop = true;
            return 'note';
          },
        ),
        isNull,
      );
    },
  );
  test(
    'real UTF-8 text files preserve physical blank pages and the tail',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final file = await File(
        '${dir.path}/test.txt',
      ).writeAsString('مقدمة\f\fالنهاية');
      final service = DocumentExtractionService(
        PdfRasterService(),
        VisionService(),
      );
      final result = await service.extract(
        filePath: file.path,
        backendText: '',
      );
      expect(result.pageTexts, ['مقدمة', '', 'النهاية']);
      expect(result.method, ExtractionMethod.localText);
    },
  );
}
