/// Intent classification for spoken commands during a Live Assist session.
///
/// Pure and static: the whole point of barge-in is that a *user* phrase steers the
/// session, so the decision "is this a stop / resume / read / question?" must be
/// testable without a microphone, a model or a device.
library;

enum VoiceIntent {
  /// Stop talking and pause automatic narration ("توقف", "اسكت", "stop").
  stop,

  /// Resume narration ("كمل", "استمر", "continue").
  resume,

  /// Read the text in view ("اقرأ النص", "مكتوب إيه").
  readText,

  /// Explain / break down what is in front of me right now ("اشرح", "اشرح الجزء
  /// ده", "وضحلي اللي قدامي", "explain this"). Distinct from [question]: the user
  /// is not asking about a detail, they are asking for a fuller description of
  /// the current moment.
  explain,

  /// Anything else: a free-form question answered from the current frame.
  question,
}

class VoiceIntentParser {
  VoiceIntentParser._();

  /// Ordered: `stop` wins over everything, because a user saying "اسكت" while the
  /// app talks must never be interpreted as a question.
  static const Map<VoiceIntent, List<String>> phrases = {
    VoiceIntent.stop: [
      // Colloquial Egyptian and MSA, plus the English a bilingual user mixes in.
      // Normalisation (below) folds the spelling variants, so "وقّف" and "وقف" are
      // one entry: hamza forms, ta-marbuta, alef-maqsura, harakat and tatweel.
      'اقف', 'أقف', 'وقف', 'وقّف', 'توقف', 'توقّف', 'قف', 'اوقف', 'أوقف',
      'اسكت', 'أسكت', 'اسكتم', 'اصمت', 'صمت', 'بس', 'خلاص', 'كفايه', 'كفاية',
      'استني', 'استنا', 'استنى', 'ثانية واحدة', 'اسمعني', 'كفاية كده', 'هدوء', 'اهدأ', 'اهدى', 'بلاش', 'ستوب',
      'stop', 'please stop', 'quiet', 'silence', 'halt', 'pause', 'enough',
    ],
    VoiceIntent.resume: [
      'كمل', 'كملي', 'كمللي', 'ارجع اوصف', 'ارجع للوصف', 'شغل الوصف تاني', 'أكمل', 'اكمل', 'استمر', 'تابع', 'رجع', 'كملان', 'continue', 'resume',
      'go on', 'carry on',
    ],
    VoiceIntent.readText: [
      'اقرأ', 'اقرا', 'اقرألي', 'اقرأ لي', 'اقرالي', 'مكتوب', 'مكتوب ايه', 'مكتوب إيه',
      'اقرالي', 'اقرالي دي', 'اقريلي', 'اقري لي', 'اقراهالي', 'اقراهولي', 'النص', 'اقرأ النص', 'اقرا النص', 'read', 'read it', 'read the text', 'what does it say',
    ],
    // Explain: "describe this more fully / break it down / what happened". Stems,
    // not full phrases, because the user attaches anything to them ("اشرح الجزء
    // ده", "اشرحلي تاني", "وضح اللي قدامي") and a fixed list would miss it.
    VoiceIntent.explain: [
      'اشرح', 'اشرحلي', 'اشرح لي', 'اشرحه', 'اشرح ده', 'اشرح الجزء', 'وضح', 'وضحلي',
      'وضح لي', 'فسر', 'فسرلي', 'فسر لي', 'فهمني', 'فهم لي', 'بسطها', 'قول تاني',
      'عيد تاني', 'إيه ده بالتفصيل', 'ايه ده بالتفصيل', 'إيه اللي حصل', 'ايه اللي حصل',
      'explain', 'clarify', 'break it down', 'elaborate', 'what happened',
      'describe it again', 'in more detail', 'more detail', 'say it again',
    ],
  };

  /// Strips Arabic diacritics/tatweel and unifies the letter forms that recognisers
  /// return inconsistently (أ/إ/آ→ا, ة→ه, ى→ي, ؤ→و), so "توقّف" and "توقف" match.
  static String normalize(String input) {
    var text = input.trim().toLowerCase();
    text = text.replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), ''); // harakat + tatweel
    text = text
        .replaceAll(RegExp('[أإآٱ]'), 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي')
        .replaceAll('ؤ', 'و')
        .replaceAll('ئ', 'ي');
    text = text.replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ');
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static final _wake = RegExp(r'^(?:يا بصير يا بصير|يا بصير|يابصير|بصير)(?: |$)');
  static bool addressed(String text) => _wake.hasMatch(normalize(text));
  static String withoutWake(String text) => normalize(text).replaceFirst(_wake, '').trim();

  /// Common short words such as "بس" also occur in questions. Treat them
  /// as interruptions only at the beginning of a request, not as conjunctions.
  static final _stopWords = phrases[VoiceIntent.stop]!.map(normalize).toSet();
  static bool _stop(String text) {
    final command = text.replaceFirst(_wake, '').replaceFirst(
        RegExp(r'^(?:لو سمحت|من فضلك|طيب|طب) '), '');
    for (final word in _stopWords) {
      if (word == 'بس' || word == 'خلاص' || word == 'بلاش') {
        if (command == word || command.startsWith('$word ')) return true;
      } else if (' $command '.contains(' $word ')) {
        return true;
      }
    }
    return false;
  }

  static bool cameraQuestion(String text) => RegExp(
    r'(?:^| )(?:قدامي|قصادي|جنبي|يميني|شمالي|شايف|لونها|لونه|شايفه|ورايا|علي اليمين|علي الشمال)(?: |$)',
  ).hasMatch(normalize(text));

  /// Classifies one recognised utterance.
  static VoiceIntent classify(String transcript) {
    final text = normalize(transcript);
    if (text.isEmpty) return VoiceIntent.question;

    // Priority: stop > resume > readText > explain > question.
    //
    // Explain is checked *after* stop, and a stop word anywhere in the phrase
    // does not swallow the rest: "خلاص وقف، اشرح الجزء ده" is a stop *and* an
    // explain (see [isUrgentStop] + [wantsExplanation]), so callers can stop and
    // then immediately explain instead of dropping half the sentence.
    if (_stop(text)) return VoiceIntent.stop;
    for (final entry in phrases.entries) {
      if (entry.key == VoiceIntent.explain || entry.key == VoiceIntent.stop) continue;
      for (final phrase in entry.value) {
        final needle = normalize(phrase);
        if (needle.isEmpty) continue;
        // Stop/resume are commands: a whole-word match anywhere in the phrase is
        // enough ("من فضلك اسكت"). Read is a verb: a substring match catches
        // "اقرأ النص" / "اقرألي ده" without matching unrelated words.
        if (entry.key == VoiceIntent.readText) {
          if (text.contains(needle)) return VoiceIntent.readText;
        } else if (text == needle || text.startsWith('$needle ') ||
            text.endsWith(' $needle') || text.contains(' $needle ')) {
          return entry.key;
        }
      }
    }
    if (wantsExplanation(text)) return VoiceIntent.explain;
    return VoiceIntent.question;
  }

  /// True when the phrase asks for an explanation of what is here / what just
  /// happened, in any phrasing. Deliberately stem-based and tolerant of extra
  /// words around the stem, because a user says "طيب اشرحلي تاني الجزء ده" and a
  /// fixed phrase list would classify that as an unrelated question.
  ///
  /// Works on normalised text, so أ/ا, ة/ه and ى/ي variants all fold first.
  static bool wantsExplanation(String transcript) {
    var text = normalize(transcript);
    if (text.isEmpty) return false;
    // "اشرح" is what the recogniser usually returns, but "شرح" appears when
    // it drops the leading alef, so the stem is matched without it.
    const stems = [
      'اوصفلي', 'اوصف لي', 'اوصف اللي', 'وصفلي', 'شايف ايه', 'اشرح', 'وضح', 'فسر', 'فهمن', 'بسط', 'تفصيل', 'اللي حصل',
      'explain', 'clarify', 'elaborate', 'break it down', 'more detail', 'what happened',
      'say it again', 'describe it again',
    ];
    for (final stem in stems) {
      if (text.contains(stem)) return true;
    }
    // Bare "شرح" only when it starts a word, so "شرح" matches but "الشرح" in an
    // unrelated question still needs one of the stems above.
    text = ' $text ';
    return text.contains(' شرح ') || text.contains(' شرحلي ');
  }

  /// True when a **partial or final** transcript contains a stop command.
  ///
  /// Separate from [classify] on purpose:
  ///  * it must fire on partials — a user saying "اقف" while the assistant reads a
  ///    long camera description is heard mid-utterance, long before the recogniser
  ///    produces a final result, and waiting for that final means several more
  ///    seconds of speech the user has already asked to stop;
  ///  * it must never depend on a network round trip (the AI router is the wrong
  ///    place to decide whether to keep talking);
  ///  * it matches whole words only, so "بس" (enough) does not fire on "بستان"
  ///    and "قف" does not fire inside "وقف" by accident — every stop phrase is
  ///    checked as its own token, and multi-word entries as a substring.
  static bool isUrgentStop(String transcript) => _stop(normalize(transcript));

  /// True when the phrase asks the app to read text rather than describe a scene.
  static bool isReadRequest(String transcript) =>
      classify(transcript) == VoiceIntent.readText;
}
