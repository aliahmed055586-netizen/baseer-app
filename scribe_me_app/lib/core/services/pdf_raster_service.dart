import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'app_logger.dart';

/// One rendered PDF page.
class PdfPageImage {
  const PdfPageImage({
    required this.path,
    required this.page,
    required this.width,
    required this.height,
  });

  final String path;
  final int page;
  final int width;
  final int height;

  File get file => File(path);

  Future<Uint8List> readBytes() => File(path).readAsBytes();
}

class PdfRenderResult {
  const PdfRenderResult({required this.pageCount, required this.pages});

  final int pageCount;
  final List<PdfPageImage> pages;

  static const PdfRenderResult unavailable = PdfRenderResult(pageCount: 0, pages: []);
}

/// Renders PDF pages to images through the platform `PdfRenderer`.
///
/// The whole reason this exists: text extraction from a scanned, complex or
/// Arabic-laid-out PDF gives empty or reversed output, and no on-device text
/// extractor in this app can fix that. Images can be read by the vision model,
/// which handles Arabic in the right order.
class PdfRasterService {
  PdfRasterService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.scribe_me.pdf');

  final MethodChannel _channel;

  /// Renders [path] (0-based [firstPage]..[lastPage], -1 = last). Never throws:
  /// a failure is logged and returned as [PdfRenderResult.unavailable] so the
  /// caller can report it in the user's language.
  Future<PdfRenderResult> renderPages(
    String path, {
    int maxDimension = 1600,
    int firstPage = 0,
    int lastPage = -1,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('renderPages', {
        'path': path,
        'maxDimension': maxDimension,
        'firstPage': firstPage,
        'lastPage': lastPage,
      });
      if (raw == null) {
        AppLogger.instance.log('pdf', 'renderer returned nothing for $path');
        return PdfRenderResult.unavailable;
      }
      final pages = <PdfPageImage>[];
      for (final entry in (raw['pages'] as List? ?? const [])) {
        final map = entry as Map<Object?, Object?>;
        pages.add(PdfPageImage(
          path: map['path'] as String,
          page: (map['page'] as num).toInt(),
          width: (map['width'] as num).toInt(),
          height: (map['height'] as num).toInt(),
        ));
      }
      final count = (raw['pageCount'] as num?)?.toInt() ?? pages.length;
      AppLogger.instance.log('pdf', 'rendered ${pages.length}/$count pages from $path');
      return PdfRenderResult(pageCount: count, pages: pages);
    } on PlatformException catch (e) {
      AppLogger.instance.log('pdf', 'render failed: ${e.code} ${e.message}');
      return PdfRenderResult.unavailable;
    } on MissingPluginException catch (e) {
      AppLogger.instance.log('pdf', 'no renderer on this platform: $e');
      return PdfRenderResult.unavailable;
    } on Object catch (e) {
      AppLogger.instance.log('pdf', 'render failed: $e');
      return PdfRenderResult.unavailable;
    }
  }

  Future<void> dispose() async {
    // Page images live in the platform cache directory; nothing to release here.
  }
}

/// Decides whether text pulled out of a PDF is worth showing or speaking.
///
/// Three defects are common enough to check for by name: nothing came out at all
/// (scanned page), what came out is control characters/glyph soup (broken font
/// map), and what came out is Arabic in *visual* order (reversed words).
class PdfTextSanity {
  PdfTextSanity._();

  /// Words whose reversed forms betray a PDF that emitted glyphs in visual order.
  static const List<String> _arabicProbes = ['في', 'من', 'على', 'هذا', 'التي', 'إلى', 'عن'];

  @visibleForTesting
  static int visibleLength(String text) =>
      text.replaceAll(RegExp(r'\s'), '').length;

  /// Letter/number ratio — glyph soup is mostly punctuation and control codes.
  @visibleForTesting
  static double letterRatio(String text) {
    final all = text.runes.where((r) => !RegExp(r'\s').hasMatch(String.fromCharCode(r)));
    if (all.isEmpty) return 0;
    final letters = all.where((r) =>
        RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(String.fromCharCode(r)));
    return letters.length / all.length;
  }

  /// True when the Arabic text looks like it was reversed by the extractor.
  static bool looksReversedArabic(String text) {
    var forward = 0;
    var reversed = 0;
    for (final probe in _arabicProbes) {
      forward += probe.allMatches(text).length;
      reversed += probe.split('').reversed.join().allMatches(text).length;
    }
    if (forward == 0 && reversed == 0) return false;
    return reversed > forward;
  }

  /// Share of characters that come from a private-use area or the Unicode
  /// replacement character.
  ///
  /// Arabic PDFs whose fonts lack a proper Unicode mapping emit years of U+E000–U+F8FF
  /// or U+FFFD: the text looks "present" and passes every length check while being
  /// completely unreadable, which is why it needs its own detector rather than being
  /// lumped in with the empty case.
  @visibleForTesting
  static double brokenRatio(String text) {
    final visible = text.runes
        .map(String.fromCharCode)
        .where((c) => c.trim().isNotEmpty)
        .toList();
    if (visible.isEmpty) return 0;
    final broken = visible.where((c) {
      final code = c.runes.first;
      return code == 0xFFFD || (code >= 0xE000 && code <= 0xF8FF);
    }).length;
    return broken / visible.length;
  }

  /// Null when the text is usable; otherwise a short machine-readable reason.
  static String? problem(String text) {
    if (text.trim().isEmpty) return 'empty';
    if (visibleLength(text) < 24) return 'too_short';
    if (brokenRatio(text) > 0.02) return 'broken_font_encoding';
    if (letterRatio(text) < 0.5) return 'glyph_soup';
    if (looksReversedArabic(text)) return 'reversed_arabic';
    return null;
  }

  static bool isUsable(String text) => problem(text) == null;

  /// Puts reversed Arabic back in logical order, per line.
  ///
  /// A best-effort repair for extraction that emitted visual order: reversing the
  /// whole line restores word order when no Latin digits/words are embedded.
  static String repairReversed(String text) => text
      .split('\n')
      .map((line) => line.contains(RegExp(r'[A-Za-z0-9]'))
          ? line
          : line.split('').reversed.join())
      .join('\n');
}
