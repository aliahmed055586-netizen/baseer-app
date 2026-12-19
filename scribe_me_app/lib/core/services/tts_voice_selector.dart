/// Chooses the best Arabic voice a device offers, with Egyptian Arabic first.
///
/// Pure on purpose: voice selection is a decision with rules (dialect priority, the
/// naming habits of the Google engine, graceful degradation), and it must be
/// testable without a phone, a TTS engine or a platform channel.
library;

/// The locale to speak, plus the voice map to hand to `flutter_tts.setVoice`.
class TtsVoiceChoice {
  const TtsVoiceChoice({
    required this.localeId,
    this.voice,
    this.reason = '',
  });

  /// e.g. `ar-EG`, `ar-SA`, `ar`.
  final String localeId;

  /// The engine's voice entry, when one was found (null → let the engine choose).
  final Map<String, String>? voice;

  /// Why this one won — logged, so "it speaks the wrong dialect" is diagnosable.
  final String reason;

  /// The `name` field of the chosen voice, for logs.
  String? get voiceName => voice?['name'];

  @override
  String toString() => 'TtsVoiceChoice($localeId, voice=${voiceName ?? 'engine default'})';
}

class TtsVoiceSelector {
  TtsVoiceSelector._();

  /// Dialect priority. Egyptian first: the app's users speak it, and an MSA voice
  /// reading colloquial text sounds wrong in a way users notice immediately.
  static const List<String> preferredRegions = ['ar-eg', 'ar-sa', 'ar'];

  /// Engine voice names that are usually the higher-quality ones. Google's TTS
  /// names Egyptian voices `ar-eg-x-egn-local`, `ar-eg-x-egn-network`, etc.
  static const List<String> qualityHints = ['neural', 'network', 'local', 'x-egn', 'x-egy'];

  static bool _installed(Map<String, String> voice) {
    final network = voice['network_required'] ?? voice['networkRequired'];
    return network == 'false' || (network == null &&
        (voice['name'] ?? '').toLowerCase().contains('local'));
  }

  /// Scores one voice. Higher is better; -1 means "not Arabic".
  static int scoreVoice(Map<String, String> voice) {
    final locale = (voice['locale'] ?? voice['language'] ?? '').toLowerCase().replaceAll('_', '-');
    if (!locale.startsWith('ar')) return -1;
    var score = 0;
    if (locale.startsWith('ar-eg')) {
      score += 100;
    } else if (locale.startsWith('ar-sa')) {
      score += 40;
    } else {
      score += 10;
    }
    final name = (voice['name'] ?? '').toLowerCase();
    // The fallback must not incur a second network wait after a cloud timeout.
    if (_installed(voice)) score += 120;
    for (var i = 0; i < qualityHints.length; i++) {
      if (name.contains(qualityHints[i])) {
        score += qualityHints.length - i; // earlier hint = better
      }
    }
    // An exact "ar-eg" with no region suffix still beats a regional non-Egyptian.
    if (locale == 'ar-eg') score += 5;
    return score;
  }

  /// Picks the voice for [voices] (the engine's `getVoices` list) and [languages]
  /// (`getLanguages`), or null when the device cannot speak Arabic at all.
  static TtsVoiceChoice? pick(
    List<Object?> voices,
    List<Object?> languages,
  ) {
    final normalised = <Map<String, String>>[];
    for (final entry in voices) {
      if (entry is Map) {
        normalised.add(entry.map((k, v) => MapEntry('$k', '$v')));
      }
    }

    if (normalised.isNotEmpty) {
      final scored = normalised
          .map((v) => (voice: v, score: scoreVoice(v)))
          .where((candidate) => candidate.score >= 0)
          .toList()
        ..sort((a, b) => b.score.compareTo(a.score));
      if (scored.isNotEmpty) {
        final best = scored.first;
        final locale = (best.voice['locale'] ?? best.voice['language'] ?? 'ar')
            .toLowerCase()
            .replaceAll('_', '-');
        // Some engines expose the Egyptian language but list only a Saudi
        // voice. A specific, different voice must not override that dialect.
        if (!_installed(best.voice) && !locale.startsWith('ar-eg') && languages.any((language) =>
            '$language'.toLowerCase().replaceAll('_','-') == 'ar-eg')) {
          return const TtsVoiceChoice(localeId: 'ar-eg', reason: 'Egyptian language installed');
        }
        return TtsVoiceChoice(
          localeId: locale,
          voice: best.voice,
          reason: 'best of ${scored.length} Arabic voices (score ${best.score})',
        );
      }
    }

    // No voice list (or none Arabic): fall back to the language list, then to the
    // bare preference — `setLanguage` will decide, and the caller degrades further.
    final codes = languages
        .map((l) => '$l'.toLowerCase().replaceAll('_', '-'))
        .where((l) => l.startsWith('ar'))
        .toList();
    for (final preferred in preferredRegions) {
      final exact = codes.where((c) => c == preferred).toList();
      if (exact.isNotEmpty) {
        return TtsVoiceChoice(localeId: exact.first, reason: 'language list match');
      }
      final regional = codes.where((c) => c.startsWith(preferred)).toList();
      if (regional.isNotEmpty) {
        return TtsVoiceChoice(localeId: regional.first, reason: 'language list prefix');
      }
    }
    if (codes.isNotEmpty) {
      return TtsVoiceChoice(localeId: codes.first, reason: 'only Arabic language listed');
    }
    return null;
  }

  /// Maps a requested locale onto what the device actually has.
  ///
  /// A caller asking for a bare `ar` (which is how the app's preferences store the
  /// narration language) gets the chosen dialect, so "prefer Egyptian" only has to
  /// be decided once, in [pick].
  static String normaliseRequest(String requested, String? chosenArabic) {
    final wanted = requested.trim().toLowerCase().replaceAll('_', '-');
    if (wanted.isEmpty) return chosenArabic ?? 'ar-EG';
    if (wanted == 'ar' || wanted == 'ar-*') return chosenArabic ?? 'ar-EG';
    // A regional request the device turned out not to have still uses the closest
    // Arabic voice rather than falling back to English.
    if (wanted.startsWith('ar') && chosenArabic != null && wanted != chosenArabic) {
      if (!wanted.startsWith('ar-eg') && !wanted.startsWith('ar-sa')) return chosenArabic;
    }
    return requested;
  }
}
