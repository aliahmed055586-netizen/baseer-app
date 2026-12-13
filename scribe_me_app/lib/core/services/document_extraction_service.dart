import 'dart:typed_data';

import '../../core/services/app_logger.dart';
import '../../core/services/image_preprocessor.dart';
import '../../core/services/pdf_raster_service.dart';
import '../../core/services/vision_service.dart';

/// How a document's text was obtained.
enum ExtractionMethod {
  /// The backend's own text extraction was good enough.
  backendText,

  /// Pages were rendered locally and read by the vision model.
  visionOcr,

  /// Nothing produced usable text.
  failed,
}

class ExtractionOutcome {
  const ExtractionOutcome({
    required this.text,
    required this.method,
    this.pageCount = 0,
    this.pageTexts = const [],
    this.problem,
  });

  final String text;
  final ExtractionMethod method;
  final int pageCount;

  /// Per-page text, in page order — what the page-by-page reader speaks.
  final List<String> pageTexts;

  /// Machine-readable reason the other methods were tried ('reversed_arabic', …).
  final String? problem;

  bool get hasText => text.trim().isNotEmpty;
}

/// Document reading: backend text when it is trustworthy, local page rendering +
/// vision OCR when it is not.
///
/// The fallback is the whole point. A scanned, complex or Arabic-laid-out PDF
/// either extracts as nothing or as glyph soup with the characters in visual
/// order; no on-device text extractor in this app can repair that, but a rendered
/// page image read by the vision model comes back in the right order and in the
/// right language.
class DocumentExtractionService {
  DocumentExtractionService(this._pdf, this._vision);

  final PdfRasterService _pdf;
  final VisionService _vision;

  /// Longest edge of a rendered page. High enough for small print, low enough that
  /// a page uploads in a second or two.
  static const int pageRenderDimension = 1600;

  /// Maximum pages read in one pass — a 300-page scan is not a real-time flow, and
  /// an unbounded loop would burn quota without telling the user anything.
  static const int maxPagesPerPass = 12;

  /// Decides what to do with a document and does it.
  Future<ExtractionOutcome> extract({
    required String filePath,
    required String backendText,
    void Function(int done, int total)? onProgress,
  }) async {
    final problem = PdfTextSanity.problem(backendText);
    if (problem == null) {
      AppLogger.instance.log('pdf', 'backend text usable (${backendText.length} chars)');
      return ExtractionOutcome(
        text: backendText,
        method: ExtractionMethod.backendText,
        pageTexts: [backendText],
      );
    }
    AppLogger.instance.log('pdf', 'backend text rejected: $problem — rendering pages');

    // A reversed-but-otherwise-intact text is recoverable without a model call.
    if (problem == 'reversed_arabic') {
      final repaired = PdfTextSanity.repairReversed(backendText);
      if (PdfTextSanity.isUsable(repaired)) {
        AppLogger.instance.log('pdf', 'repaired reversed Arabic locally');
        return ExtractionOutcome(
          text: repaired,
          method: ExtractionMethod.backendText,
          problem: problem,
          pageTexts: [repaired],
        );
      }
    }

    final rendered = await _pdf.renderPages(
      filePath,
      maxDimension: pageRenderDimension,
      lastPage: maxPagesPerPass - 1,
    );
    if (rendered.pages.isEmpty) {
      AppLogger.instance.log('pdf', 'renderer produced no pages for $filePath');
      return ExtractionOutcome(
        text: '',
        method: ExtractionMethod.failed,
        problem: problem,
      );
    }

    final pageTexts = <String>[];
    var done = 0;
    for (final page in rendered.pages) {
      onProgress?.call(done, rendered.pages.length);
      String? text;
      try {
        final bytes = await page.readBytes();
        final description = await _vision.readText(bytes);
        text = description.text?.trim();
        if (text != null && text.isEmpty) text = null;
      } on Object catch (e) {
        // One bad page must not lose the other eleven.
        AppLogger.instance.log('pdf', 'page ${page.page + 1} OCR failed: $e');
      }
      pageTexts.add(text ?? '');
      done++;
      onProgress?.call(done, rendered.pages.length);
    }

    final combined = pageTexts.where((t) => t.isNotEmpty).join('\n\n');
    if (combined.trim().isEmpty) {
      AppLogger.instance.log('pdf', 'vision OCR produced no text (${rendered.pageCount} pages)');
      return ExtractionOutcome(
        text: '',
        method: ExtractionMethod.failed,
        pageCount: rendered.pageCount,
        problem: problem,
      );
    }
    AppLogger.instance.log(
      'pdf',
      'vision OCR read ${pageTexts.where((t) => t.isNotEmpty).length}/${rendered.pageCount} '
          'pages (${combined.length} chars)',
    );
    return ExtractionOutcome(
      text: combined,
      method: ExtractionMethod.visionOcr,
      pageCount: rendered.pageCount,
      pageTexts: pageTexts,
      problem: problem,
    );
  }

  /// Reads an image (Snap & Scribe / gallery) and returns its text.
  ///
  /// Images used to be pushed through the *document* pipeline, which is why
  /// labels, screens and pages read poorly: no EXIF handling, no OCR prompt.
  Future<ExtractionOutcome> extractImage(
    Uint8List raw, {
    int maxDimension = ImagePreprocessor.defaultMaxDimension,
  }) async {
    final prepared = await ImagePreprocessor.prepare(raw, maxDimension: maxDimension);
    try {
      final description = await _vision.readText(prepared);
      final text = description.text?.trim() ?? '';
      if (text.isEmpty) {
        AppLogger.instance.log(
          'scan',
          'image OCR produced nothing (${description.note ?? description.source.name})',
        );
        return ExtractionOutcome(
          text: '',
          method: ExtractionMethod.failed,
          problem: description.note ?? description.source.name,
        );
      }
      AppLogger.instance.log('scan', 'image OCR read ${text.length} chars');
      return ExtractionOutcome(
        text: text,
        method: ExtractionMethod.visionOcr,
        pageCount: 1,
        pageTexts: [text],
      );
    } on Object catch (e) {
      AppLogger.instance.log('scan', 'image OCR failed: $e');
      return ExtractionOutcome(
        text: '',
        method: ExtractionMethod.failed,
        problem: '$e',
      );
    }
  }

  /// Summarises the extracted text with AI (see [VisionService.summarizeText]).
  Future<String?> summarizeDocument({required String context}) async {
    final description = await _vision.summarizeText(context);
    return description.text;
  }

  /// Answers a document question from the extracted text.
  Future<String?> answerDocument({required String context, required String question}) async {
    final description = await _vision.answerFromText(context: context, question: question);
    return description.text;
  }

  /// Reads one already-rendered page (used by the page-by-page reader).
  Future<String?> readPage(PdfPageImage page) async {
    try {
      final description = await _vision.readText(await page.readBytes());
      return description.text?.trim();
    } on Object catch (e) {
      AppLogger.instance.log('pdf', 'page read failed: $e');
      return null;
    }
  }
}
