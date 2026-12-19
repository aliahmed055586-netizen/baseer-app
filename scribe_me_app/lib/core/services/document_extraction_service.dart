import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:dio/dio.dart' show CancelToken;

import '../../core/services/app_logger.dart';
import 'book_analysis.dart';
import '../../core/services/image_preprocessor.dart';
import '../../core/services/pdf_raster_service.dart';
import '../../core/services/vision_service.dart';

/// How a document's text was obtained.
enum ExtractionMethod {
  localText,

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

  bool get connected => _vision.hasSceneProvider;

  static List<String> _cleanPages(List<String> raw) => raw.map(_clean).toList();

  static String _clean(String text) {
    final value = text.trim();
    if (value.isEmpty ||
        value.length > 100000 ||
        PdfTextSanity.brokenRatio(value) > 0.03 ||
        !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(value))
      return '';
    if (value.length > 40 && PdfTextSanity.looksReversedArabic(value))
      return '';
    return value;
  }

  Future<String?> pageAt(
    String path,
    int index, {
    CancelToken? cancelToken,
  }) async {
    if (!connected || path.toLowerCase().endsWith('.txt')) return null;
    final rendered = await _pdf.renderPages(
      path,
      firstPage: index,
      lastPage: index,
      maxDimension: pageRenderDimension,
    );
    if (rendered.pages.length != 1 || rendered.pages.single.page != index) {
      for (final page in rendered.pages) {
        await _release(page);
      }
      return null;
    }
    final page = rendered.pages.single;
    try {
      if (cancelToken?.isCancelled == true) return null;
      return await readPage(page, cancelToken: cancelToken);
    } finally {
      await _release(page);
    }
  }

  Future<void> _release(PdfPageImage page) async {
    if (!page.file.uri.pathSegments.last.startsWith('baseer_pdf_')) return;
    try {
      await page.file.delete();
    } on FileSystemException {
      /* Android cache eviction */
    }
  }

  /// Decides what to do with a document and does it.
  Future<ExtractionOutcome> extract({
    required String filePath,
    required String backendText,
    void Function(int done, int total)? onProgress,
  }) async {
    if (backendText.isEmpty && await File(filePath).exists()) {
      if (filePath.toLowerCase().endsWith('.txt')) {
        final text = await File(filePath).readAsString();
        final pages = [
          for (final section in text.split('\f'))
            ...BookAnalysis.chunks(section, size: 4000),
        ];
        return ExtractionOutcome(
          text: text,
          method: ExtractionMethod.localText,
          pageCount: pages.length,
          pageTexts: pages,
        );
      }
      try {
        final raw = await const MethodChannel(
          'baseer/files',
        ).invokeListMethod<String>('pdfText', {'path': filePath});
        if (raw != null && raw.isNotEmpty) {
          final pages = await compute(_cleanPages, raw);
          if (pages.first.isEmpty && _vision.hasSceneProvider) {
            pages[0] = await pageAt(filePath, 0) ?? '';
          }
          return ExtractionOutcome(
            text: pages.join('\n\n'),
            pageCount: pages.length,
            method: ExtractionMethod.localText,
            pageTexts: pages,
          );
        }
      } on Object {
        AppLogger.instance.log('pdf', 'text layer unavailable; using renderer');
      }
    }
    final problem = PdfTextSanity.problem(backendText);
    if (problem == null) {
      AppLogger.instance.log(
        'pdf',
        'backend text usable (${backendText.length} chars)',
      );
      return ExtractionOutcome(
        text: backendText,
        method: ExtractionMethod.backendText,
        pageTexts: [backendText],
      );
    }
    AppLogger.instance.log(
      'pdf',
      'backend text rejected: $problem — rendering pages',
    );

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
      lastPage: 0,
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
        // Keep the physical slot available for a later retry.
        AppLogger.instance.log('pdf', 'page ${page.page + 1} OCR failed: $e');
      }
      await _release(page);
      pageTexts.add(text ?? '');
      done++;
      onProgress?.call(done, rendered.pages.length);
    }

    while (pageTexts.length < rendered.pageCount) {
      pageTexts.add('');
    }
    final combined = pageTexts.where((t) => t.isNotEmpty).join('\n\n');
    if (combined.trim().isEmpty) {
      AppLogger.instance.log(
        'pdf',
        'vision OCR produced no text (${rendered.pageCount} pages)',
      );
      return ExtractionOutcome(
        text: '',
        method: ExtractionMethod.failed,
        pageCount: rendered.pageCount,
        pageTexts: pageTexts,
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
    final prepared = await ImagePreprocessor.prepare(
      raw,
      maxDimension: maxDimension,
    );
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

  Future<String?> analyzeBook(
    String text,
    String? question,
    CancelToken token,
  ) async {
    final response = question == null
        ? await _vision.summarizeText(text, cancelToken: token)
        : await _vision.answerFromText(
            context: text,
            question: question,
            cancelToken: token,
          );
    return response.text;
  }

  /// Summarises the extracted text with AI (see [VisionService.summarizeText]).
  Future<String?> summarizeDocument({required String context}) async {
    final description = await _vision.summarizeText(context);
    return description.text;
  }

  /// Answers a document question from the extracted text.
  Future<String?> answerDocument({
    required String context,
    required String question,
  }) async {
    final description = await _vision.answerFromText(
      context: context,
      question: question,
    );
    return description.text;
  }

  /// Reads one already-rendered page (used by the page-by-page reader).
  Future<String?> readPage(
    PdfPageImage page, {
    CancelToken? cancelToken,
  }) async {
    try {
      final description = await _vision.readText(
        await page.readBytes(),
        cancelToken: cancelToken,
      );
      return description.text?.trim();
    } on Object catch (e) {
      AppLogger.instance.log('pdf', 'page read failed: $e');
      return null;
    }
  }
}
