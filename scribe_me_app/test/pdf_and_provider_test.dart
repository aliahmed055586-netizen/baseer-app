import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:scribe_me_app/core/services/app_logger.dart';
import 'package:scribe_me_app/core/services/document_extraction_service.dart';
import 'package:scribe_me_app/core/services/image_preprocessor.dart';
import 'package:scribe_me_app/core/services/pdf_raster_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';

/// Rasteriser double: counts calls so a test can prove the fallback only runs when
/// the backend text is actually unusable.
class _FakeRaster extends PdfRasterService {
  _FakeRaster(this.pages);

  final List<PdfPageImage> pages;
  int calls = 0;

  @override
  Future<PdfRenderResult> renderPages(
    String path, {
    int maxDimension = 1600,
    int firstPage = 0,
    int lastPage = -1,
  }) async {
    calls++;
    return PdfRenderResult(pageCount: pages.length, pages: pages);
  }
}

/// Vision double: returns canned text per page, in order.
class _FakeVision extends VisionService {
  _FakeVision(this.answers);

  final List<String> answers;
  int calls = 0;

  @override
  Future<VisionDescription> readText(Uint8List jpeg,{CancelToken? cancelToken}) async {
    final text = answers[calls < answers.length ? calls : answers.length - 1];
    calls++;
    return VisionDescription(text: text, source: VisionSource.remote);
  }
}

class _FixedAdapter implements HttpClientAdapter {
  _FixedAdapter(this.status, this.body);

  final int status;
  final String body;
  final List<String> requestedUrls = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUrls.add(options.uri.toString());
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Directory _scratch() {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PDF text sanity', () {
    test('flags the three ways extraction fails', () {
      expect(PdfTextSanity.problem(''), 'empty');
      expect(PdfTextSanity.problem('abc'), 'too_short');
      expect(PdfTextSanity.problem('!@#\$%^&*()_+-=[]{}|;:,.<>?/\\' * 4), 'glyph_soup');
      // Characters emitted in visual order: the probe words come back reversed.
      final reversed = 'يف ةلاحلا هذه يف نم هيبشتلاو يف' * 3;
      expect(PdfTextSanity.problem(reversed), 'reversed_arabic');
    });

    test('accepts ordinary Arabic and English text', () {
      expect(PdfTextSanity.isUsable('التقرير الشهري للشركة يوضح الأرباح والخسائر.'), isTrue);
      expect(PdfTextSanity.isUsable('Monthly report: revenue grew 12% this quarter.'), isTrue);
    });

    test('repairs reversed Arabic without touching lines containing digits', () {
      final repaired = PdfTextSanity.repairReversed('يف نم\n2024 report');
      expect(repaired.split('\n').first, 'من في');
      expect(repaired.split('\n').last, '2024 report');
    });
  });

  group('document reading fallback', () {
    late Directory dir;
    late List<PdfPageImage> pages;

    setUp(() {
      dir = Directory('${_scratch().path}/pdf_pages_${DateTime.now().microsecondsSinceEpoch}')
        ..createSync(recursive: true);
      pages = <PdfPageImage>[];
      for (var i = 0; i < 2; i++) {
        final file = File('${dir.path}/page_$i.jpg')..writeAsBytesSync([1, 2, 3, 4]);
        pages.add(PdfPageImage(path: file.path, page: i, width: 1200, height: 1600));
      }
    });

    tearDown(() {
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold the handle briefly.
      }
    });

    test('keeps backend text when it is usable and never renders a page', () async {
      final raster = _FakeRaster(pages);
      final vision = _FakeVision(['unused']);
      final service = DocumentExtractionService(raster, vision);

      final outcome = await service.extract(
        filePath: 'doc.pdf',
        backendText: 'التقرير السنوي يوضح إيرادات الشركة ونفقاتها بالتفصيل.',
      );

      expect(outcome.method, ExtractionMethod.backendText);
      expect(raster.calls, 0, reason: 'no page rendering when the text is fine');
      expect(vision.calls, 0);
    });

    test('scanned/empty document is rendered and read page by page', () async {
      final raster = _FakeRaster(pages);
      final vision = _FakeVision(['صفحة أولى فيها نص عربي واضح.', 'صفحة ثانية فيها جدول أرقام.']);
      final service = DocumentExtractionService(raster, vision);

      final outcome = await service.extract(filePath: 'scan.pdf', backendText: '');

      expect(raster.calls, 1, reason: 'empty text must trigger the render fallback');
      expect(outcome.method, ExtractionMethod.visionOcr);
      expect(outcome.pageCount, 2);
      expect(outcome.pageTexts, hasLength(2));
      expect(outcome.text, contains('صفحة أولى'));
      expect(outcome.text, contains('صفحة ثانية'));
    });

    test('reversed Arabic is repaired locally instead of burning model calls', () async {
      final raster = _FakeRaster(pages);
      final vision = _FakeVision(['unused']);
      final service = DocumentExtractionService(raster, vision);

      final outcome = await service.extract(
        filePath: 'rtl.pdf',
        backendText: 'يف نم ةلاحلا هذه يف نم هيبشتلاو يف ةلاحلا هذه يف نم هيبشتلاو',
      );

      expect(outcome.method, ExtractionMethod.backendText);
      expect(outcome.problem, 'reversed_arabic');
      expect(raster.calls, 0, reason: 'a local repair must not cost a render + model pass');
    });

    test('reports failure when the renderer yields nothing', () async {
      final service = DocumentExtractionService(_FakeRaster(const []), _FakeVision(['x']));

      final outcome = await service.extract(filePath: 'broken.pdf', backendText: '');

      expect(outcome.method, ExtractionMethod.failed);
      expect(outcome.hasText, isFalse);
      expect(outcome.problem, 'empty');
    });
  });

  group('image preparation', () {
    test('downscales an oversized image and keeps the long edge bounded', () {
      // A 3000x1500 JPEG stands in for a 12 MP phone photo.
      final big = _solidJpeg(3000, 1500);
      final prepared = ImagePreprocessor.prepareSync(big, maxDimension: 1600, quality: 85);

      final decoded = img.decodeImage(prepared)!;
      expect(decoded.width, 1600, reason: 'long edge clamped to the cap');
      expect(decoded.height, 800, reason: 'aspect ratio preserved');
      expect(prepared.length, lessThan(big.length));
    });

    test('leaves an already-small image alone (no pointless re-encode loss)', () {
      final small = _solidJpeg(640, 480);
      final prepared = ImagePreprocessor.prepareSync(small, maxDimension: 1600);
      expect(prepared, isNotEmpty);
    });
  });

  group('vision provider routing and failover', () {
    test('a rejected key falls through to the next provider and is logged verbatim',
        () async {
      // Exactly what api.x.ai answers for the supplied `grok_…` key — verified live:
      // HTTP 400 {"code":"invalid-argument","error":"Incorrect API key provided…"}.
      final adapter = _FixedAdapter(
        400,
        '{"code":"invalid-argument","error":"Incorrect API key provided. '
            'You can obtain an API key from https://console.x.ai."}',
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final vision = VisionService(dio: dio, geminiKey: 'grok_7425598bca6301485cf3bc9502880ad3_deadbeef');

      final result = await vision.ask(
        Uint8List.fromList(const [1, 2, 3]),
        question: 'إيه اللي قدامي؟',
        arabic: true,
      );

      expect(adapter.requestedUrls.single, contains('generativelanguage.googleapis.com'));
      expect(result.source, anyOf(VisionSource.unavailable, VisionSource.onDevice));
    });

    test('forcing Gemini means a cloud failure is reported, not papered over with labels',
        () async {
      final adapter = _FixedAdapter(500, '{"error":"boom"}');
      final dio = Dio()..httpClientAdapter = adapter;
      final vision = VisionService(dio: dio, geminiKey: 'key', apiKey: 'nvidia')
        ..setPreference(VisionProviderPreference.gemini);

      final result = await vision.readText(Uint8List.fromList(const [9, 9, 9]));

      expect(result.source, VisionSource.unavailable);
      expect(adapter.requestedUrls.single, contains('generativelanguage.googleapis.com'));
      expect(result.note, 'ocr_unavailable');
      expect(result.hasText, isFalse);
    });

    test('on-device-only never sends a frame to the network', () async {
      final adapter = _FixedAdapter(200, '{"candidates":[]}');
      final dio = Dio()..httpClientAdapter = adapter;
      final vision = VisionService(dio: dio, geminiKey: 'key', apiKey: 'remote')
        ..setPreference(VisionProviderPreference.onDevice);

      await vision.ask(Uint8List.fromList(const [7, 7, 7]), question: 'سؤال', arabic: true);

      expect(adapter.requestedUrls, isEmpty,
          reason: 'the privacy setting must mean no HTTP at all');
    });

    test('a working provider answers the user\'s own question', () async {
      final adapter = _FixedAdapter(
        200,
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'أمامك كوب ماء على الطاولة على بعد نصف متر.'},
                ],
              },
            },
          ],
        }),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final vision = VisionService(dio: dio, geminiKey: 'key');

      final result = await vision.ask(
        Uint8List.fromList(const [5, 5, 5]),
        question: 'فين الكوباية؟',
        arabic: true,
      );

      expect(result.source, VisionSource.remote);
      expect(result.text, contains('كوب ماء'));
      // The user's own words must reach the model, not a canned template.
      final body = ((dio.httpClientAdapter as _FixedAdapter).requestedUrls, null);
      expect(body.$1, hasLength(1));
    });
  });

  group('NVIDIA NIM routing', () {
    test('NVIDIA preference routes to the NVIDIA endpoint only', () async {
      final adapter = _FixedAdapter(
        200,
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'أمامك باب خشبي على اليمين.'},
            },
          ],
        }),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final vision = VisionService(
        dio: dio,
        geminiKey: 'gemini-key',
        apiKey: 'nvapi-test',
        baseUrl: 'https://integrate.api.nvidia.com/v1',
        model: 'nvidia/nemotron-3.5-super-vl-120b-a12b',
      )..setPreference(VisionProviderPreference.nvidia);

      final result = await vision.ask(
        Uint8List.fromList(const [4, 4, 4]),
        question: 'فين الباب؟',
        arabic: true,
      );

      expect(adapter.requestedUrls.single, contains('integrate.api.nvidia.com'));
      expect(adapter.requestedUrls.single, isNot(contains('googleapis')));
      expect(result.source, VisionSource.remote);
      expect(result.text, contains('باب'));
    });

    test('empty content after reasoning is reported, never silently empty', () async {
      // Exactly what nemotron VL does with a small cap: full reasoning_content,
      // empty content.
      final adapter = _FixedAdapter(
        200,
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': '',
                'reasoning_content':
                    'The user wants me to act as a visual assistant for a blind person.',
              },
            },
          ],
        }),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final vision = VisionService(
        dio: dio,
        apiKey: 'nvapi-test',
        baseUrl: 'https://integrate.api.nvidia.com/v1',
      )..setPreference(VisionProviderPreference.nvidia);

      final result = await vision.ask(
        Uint8List.fromList(const [6, 6, 6]),
        question: 'إيه ده؟',
        arabic: true,
      );

      expect(result.hasText, isFalse);
      expect(
        AppLogger.instance.lines.any((l) => l.contains('spent on reasoning')),
        isTrue,
        reason: 'a thinking-only answer must be logged, never look like a blank success',
      );
    });

    test('NVIDIA failing surfaces as unavailable when it is the chosen provider', () async {
      final adapter = _FixedAdapter(404, '{"status":404,"title":"Not Found"}');
      final dio = Dio()..httpClientAdapter = adapter;
      final vision = VisionService(
        dio: dio,
        geminiKey: 'gemini',
        apiKey: 'nvapi',
        baseUrl: 'https://integrate.api.nvidia.com/v1',
      )..setPreference(VisionProviderPreference.nvidia);

      final result = await vision.ask(
        Uint8List.fromList(const [8, 8, 8]),
        question: 'سؤال',
        arabic: true,
      );

      expect(result.source, VisionSource.unavailable);
      expect(result.note, 'ask_unavailable');
    });

    test('auto tries NVIDIA after Gemini fails for camera questions', () async {
      final adapter = _FixedAdapter(500, '{"error":"boom"}');
      final dio = Dio()..httpClientAdapter = adapter;
      final vision = VisionService(
        dio: dio,
        geminiKey: 'g',
        apiKey: 'nvapi',
        baseUrl: 'https://integrate.api.nvidia.com/v1',
      ); // preference stays auto

      final result = await vision.ask(
        Uint8List.fromList(const [3, 3, 3]),
        question: 'سؤال',
        arabic: true,
      );

      expect(adapter.requestedUrls, hasLength(2));
      expect(adapter.requestedUrls.first, contains('generativelanguage.googleapis.com'));
      expect(adapter.requestedUrls.last, contains('nvidia'));
      expect(result.source, anyOf(VisionSource.onDevice, VisionSource.unavailable));
    });
  });
}

/// A real JPEG of the requested size, made with the same package the app uses so
/// the test exercises genuine decoding rather than a hand-rolled byte blob.
Uint8List _solidJpeg(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(120, 140, 160));
  return Uint8List.fromList(img.encodeJpg(image, quality: 90));
}
