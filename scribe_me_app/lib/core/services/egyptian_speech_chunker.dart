/// Splits spoken text into sentence-sized chunks for the Azure TTS queue.
///
/// Why chunk at all: the proxy has to synthesize the whole MP3 before the first
/// byte can play, so time-to-first-audio grows with the length of the request.
/// Speaking a long scene description as one request means seconds of silence;
/// speaking it as sentences means the first sentence starts almost immediately
/// while the rest is still being fetched.
///
/// Pure on purpose: chunking has rules (sentence boundaries, Arabic punctuation,
/// a hard cap for very long sentences) and they are tested without a network.
library;

class EgyptianSpeechChunker {
  EgyptianSpeechChunker._();

  /// Arabic sentence enders plus the ASCII ones, because model output mixes
  /// both (`؟`, `!`, `.`, `،` for clause breaks, and newlines).
  static const Set<String> _sentenceEnders = {'؟', '?', '!', '.', '۔', '…'};

  /// Clause separators: kept inside a chunk if the sentence is still short, but
  /// a good split point when a sentence runs long.
  static const Set<String> _clauseEnders = {'،', ',', '؛', ';', ':', '\n'};

  /// Hard cap: Azure rejects very long input, and a 600-character chunk defeats
  /// the purpose of chunking. A chunk never exceeds this.
  static const int maxChunkLength = 280;

  /// Below this, a chunk is not worth its own round trip: it is merged into the
  /// previous one so the queue does not stutter on "نعم.".
  static const int minChunkLength = 8;

  /// Splits [text] into ordered, non-empty chunks. Joining the result with a
  /// space reproduces the meaningful content of the input (whitespace aside),
  /// and no chunk is ever empty or repeated.
  static List<String> split(String text, {int maxLength = maxChunkLength}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];

    final sentences = <String>[];
    final buffer = StringBuffer();

    void flush() {
      final sentence = buffer.toString().trim();
      if (sentence.isNotEmpty) sentences.add(sentence);
      buffer.clear();
    }

    for (final rune in trimmed.runes) {
      final char = String.fromCharCode(rune);
      buffer.write(char);
      if (_sentenceEnders.contains(char)) {
        // Absorb trailing spaces so the next sentence starts clean.
        flush();
      }
    }
    flush();

    // Long sentences are split at clause boundaries, then hard-wrapped.
    final chunks = <String>[];
    for (final sentence in sentences) {
      for (final piece in _fit(sentence, maxLength)) {
        // Merge a tiny tail into the previous chunk instead of queueing "نعم.".
        if (chunks.isNotEmpty && piece.length < minChunkLength &&
            chunks.last.length + 1 + piece.length <= maxLength) {
          chunks[chunks.length - 1] = '${chunks.last} $piece'.trim();
        } else {
          chunks.add(piece);
        }
      }
    }
    return chunks;
  }

  /// Breaks [sentence] into pieces of at most [maxLength], preferring clause
  /// punctuation, then word boundaries, and only cutting mid-word as a last
  /// resort (a single 400-character URL, for example).
  static List<String> _fit(String sentence, int maxLength) {
    if (sentence.length <= maxLength) return [sentence];

    final pieces = <String>[];
    var rest = sentence;
    while (rest.length > maxLength) {
      final window = rest.substring(0, maxLength);
      var cut = -1;
      for (var i = window.length - 1; i > maxLength ~/ 2; i--) {
        if (_clauseEnders.contains(window[i])) {
          cut = i + 1;
          break;
        }
      }
      if (cut == -1) {
        final space = window.lastIndexOf(' ');
        cut = space > maxLength ~/ 2 ? space : maxLength;
      }
      pieces.add(rest.substring(0, cut).trim());
      rest = rest.substring(cut).trim();
    }
    if (rest.isNotEmpty) pieces.add(rest);
    return pieces.where((p) => p.isNotEmpty).toList();
  }

  /// Shortens a very long chunk for the log line (never for speech).
  static String preview(String text, {int max = 48}) =>
      text.length <= max ? text : '${text.substring(0, max)}…';
}
