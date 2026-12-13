/// One spoken narration beat with the elapsed session time it belongs to.
class NarrationBeat {
  const NarrationBeat({
    required this.text,
    required this.elapsedSeconds,
    this.priority = false,
    this.analysisMs,
    this.source = 'vision',
  });

  final String text;
  final int elapsedSeconds;
  /// Capture through analysis. Excludes voice synthesis and playback.
  final int? analysisMs;

  /// `true` for safety-critical notices (obstacles, screen-share changes…).
  final bool priority;
  final String source;
}
