import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:image/image.dart' as img;

/// Prepares a captured or picked image for the vision model.
///
/// Two defects this exists to prevent, both of which made printed Arabic on
/// labels and documents unreadable:
///  * **EXIF rotation ignored** — a portrait photo came out sideways, so the model
///    described a rotated page and the OCR read nothing sensible.
///  * **Over-compression** — thumbnails small enough that small print dissolved
///    into mush. 1600 px on the long edge keeps a page of text legible while
///    staying a sensible upload (a few hundred KB).
class ImagePreprocessor {
  ImagePreprocessor._();

  static const int defaultMaxDimension = 1600;
  static const int defaultQuality = 88;

  /// Bakes the EXIF orientation, scales to [maxDimension] and re-encodes as JPEG.
  ///
  /// Runs on a background isolate: decoding a 12 MP phone photo on the UI isolate
  /// is a visible stall. Any failure returns the original bytes — a slightly
  /// imperfect image still reads better than no image.
  static Future<Uint8List> prepare(
    Uint8List raw, {
    int maxDimension = defaultMaxDimension,
    int quality = defaultQuality,
  }) async {
    try {
      return await compute(_prepareSync, <String, Object>{
        'bytes': raw,
        'maxDimension': maxDimension,
        'quality': quality,
      });
    } on Object {
      return raw;
    }
  }

  /// The isolate entry point (also directly testable).
  static Uint8List _prepareSync(Map<String, Object> args) =>
      prepareSync(
        args['bytes']! as Uint8List,
        maxDimension: args['maxDimension']! as int,
        quality: args['quality']! as int,
      );

  /// Pure synchronous core: orientation → resize → JPEG.
  @visibleForTesting
  static Uint8List prepareSync(
    Uint8List raw, {
    int maxDimension = defaultMaxDimension,
    int quality = defaultQuality,
  }) {
    final decoded = img.decodeImage(raw);
    if (decoded == null) return raw;
    // `bakeOrientation` is what stops a portrait shot arriving sideways.
    var frame = img.bakeOrientation(decoded);
    final longest = math.max(frame.width, frame.height);
    if (longest > maxDimension) {
      frame = frame.width >= frame.height
          ? img.copyResize(frame, width: maxDimension, interpolation: img.Interpolation.linear)
          : img.copyResize(frame, height: maxDimension, interpolation: img.Interpolation.linear);
    }
    return Uint8List.fromList(img.encodeJpg(frame, quality: quality));
  }
}
