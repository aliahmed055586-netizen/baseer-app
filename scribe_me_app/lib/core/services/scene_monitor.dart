import 'dart:typed_data';

enum SceneEvent { unchanged, changed, obscured, restored }

/// Sample the raw Y plane, including its row padding. No RGB conversion,
/// image retention or identity recognition. Thresholds are conservative
/// heuristics, not object, distance or navigation judgments.
class SceneMonitor {
  Uint8List? _anchor;
  int _changes = 0;
  bool obscured = false;
  int? _rotation;

  SceneEvent inspect(
    Uint8List y,
    int width,
    int height,
    int row,
    int stride,
    int rotation,
  ) {
    if (width <= 0 ||
        height <= 0 ||
        stride < 1 ||
        row < (width - 1) * stride + 1 ||
        y.length <= (height - 1) * row + (width - 1) * stride) {
      throw const FormatException('Invalid luminance plane');
    }
    final grid = Uint8List(12 * 8);
    int low = 0, high = 0, different = 0;
    final anchor = _anchor;
    for (int j = 0; j < 8; j++) {
      final offset = ((2 * j + 1) * height ~/ 16) * row;
      for (int i = 0; i < 12; i++) {
        final index = j * 12 + i;
        final sample = y[offset + ((2 * i + 1) * width ~/ 24) * stride];
        grid[index] = sample;
        if (sample <= 26) low++;
        if (sample >= 232) high++;
        if (anchor != null && (anchor[index] - sample).abs() > 42) different++;
      }
    }
    if (low >= 93 || high >= 93) {
      _anchor = null;
      _changes = 0;
      if (obscured) return SceneEvent.unchanged;
      obscured = true;
      return SceneEvent.obscured;
    }
    final restored = obscured;
    obscured = false;
    final rotated = _rotation != null && _rotation != rotation;
    _rotation = rotation;
    _changes = different >= 52 ? _changes + 1 : 0;
    if (anchor == null || rotated || _changes >= 2) {
      _anchor = grid;
      _changes = 0;
      if (restored) return SceneEvent.restored;
      if (anchor != null) return SceneEvent.changed;
    }
    return SceneEvent.unchanged;
  }
}
