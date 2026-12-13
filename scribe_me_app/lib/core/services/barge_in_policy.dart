
/// When a partial speech result is allowed to interrupt the assistant.
///
/// Barge-in trades two failure modes against each other: a gate that is too
/// strict leaves the user talking to a machine that will not stop, and one that
/// is too loose lets the recogniser hear the app's own voice and cut itself off.
/// The rules are pure so they can be pinned by tests.
class BargeInPolicy {
  BargeInPolicy._();

  /// The microphone cannot have picked up the user this soon after the assistant
  /// started speaking — anything recognised inside this window is the assistant's
  /// own first syllable coming back through the speaker.
  static const Duration echoGuard = Duration(milliseconds: 450);

  /// A single short syllable ("ا...") is noise; a real barge-in is a word.
  static const int minCharacters = 2;

  /// Decides whether [transcript] may interrupt, given how long the assistant has
  /// been speaking (null = not speaking at all).
  static bool shouldInterrupt({
    required String transcript,
    required bool speaking,
    Duration? sinceSpeechStart,
  }) {
    final text = transcript.trim();
    if (text.length < minCharacters) return false;
    // Not speaking: nothing to interrupt, the caller just processes the phrase.
    if (!speaking) return false;
    if (sinceSpeechStart == null) return true;
    return sinceSpeechStart >= echoGuard;
  }

  /// Ducking is not an option with a single audio stream, so the recogniser is
  /// restarted after this long once narration stops — long enough that the tail of
  /// the spoken sentence is out of the microphone's buffer.
  static const Duration resumeListeningDelay = Duration(milliseconds: 250);
}
