/// Egyptian-Arabic neural voice settings for the Azure Speech path.
///
/// Pure on purpose: which voice, how fast, and how much prosody help are
/// decisions with rules, and they must be testable without a phone, a network
/// or an Azure account. The proxy that actually calls Azure reads the same
/// identifiers from the request, so this class is the single source of truth
/// for the voice names.
library;

/// The two Egyptian voices offered in-app. Both are Azure neural voices that
/// speak Egyptian colloquial natively; nothing here converts the text to MSA.
enum EgyptianVoice {
  male('ar-EG-ShakirNeural', 'شاكر', 'صوت رجالي مصري'),
  female('ar-EG-SalmaNeural', 'سلمى', 'صوت نسائي مصري');

  const EgyptianVoice(this.azureId, this.displayName, this.description);

  /// The Azure voice id, e.g. `ar-EG-ShakirNeural`.
  final String azureId;
  final String displayName;
  final String description;

  static EgyptianVoice fromId(String? id) => values.firstWhere(
        (v) => v.azureId == id,
        orElse: () => EgyptianVoice.male,
      );

  /// Stored preference value (the enum name, stable across renames of the id).
  String get prefValue => name;

  static EgyptianVoice fromPref(String? value) => values.firstWhere(
        (v) => v.name == value,
        orElse: () => EgyptianVoice.male,
      );
}

/// Speech rate presets, mapped to Azure's `rate` percentage.
///
/// Slow is the default for long listening sessions: blind users consume much
/// more speech than sighted users read text, and a comfortable-but-slower pace
/// is what makes hour-long sessions bearable.
enum SpeechPace {
  slow('بطيء وواضح', '-12%'),
  normal('عادي', '0%'),
  fast('سريع', '+18%');

  const SpeechPace(this.label, this.azureRate);

  final String label;
  final String azureRate;

  static SpeechPace fromPref(String? value) => values.firstWhere(
        (v) => v.name == value,
        orElse: () => SpeechPace.slow,
      );
}

/// How much prosody shaping is applied for clarity.
///
/// `clear` adds short pauses at punctuation and a slightly reduced rate on
/// sentence ends, which measurably helps comprehension when the listener is
/// also trying to walk, or is tired at the end of a long session.
enum ProsodyLevel {
  natural('طبيعي'),
  clear('واضح أكتر');

  const ProsodyLevel(this.label);

  final String label;

  static ProsodyLevel fromPref(String? value) => values.firstWhere(
        (v) => v.name == value,
        orElse: () => ProsodyLevel.clear,
      );
}

/// Immutable snapshot of the user's speech preferences.
class EgyptianSpeechConfig {
  const EgyptianSpeechConfig({
    this.voice = EgyptianVoice.male,
    this.pace = SpeechPace.slow,
    this.prosody = ProsodyLevel.clear,
  });

  final EgyptianVoice voice;
  final SpeechPace pace;
  final ProsodyLevel prosody;

  EgyptianSpeechConfig copyWith({
    EgyptianVoice? voice,
    SpeechPace? pace,
    ProsodyLevel? prosody,
  }) =>
      EgyptianSpeechConfig(
        voice: voice ?? this.voice,
        pace: pace ?? this.pace,
        prosody: prosody ?? this.prosody,
      );

  /// Azure SSML rate for the chosen pace (clamped to what Azure accepts).
  String get azureRate => pace.azureRate;

  /// Extra pause inserted after sentence punctuation when clarity is on.
  String get sentencePause => prosody == ProsodyLevel.clear ? '320ms' : '150ms';

  /// Pitch: kept at the voice's own pitch. A shifted pitch is the quickest way
  /// to make Arabic sound synthetic, so clarity is achieved with pauses and
  /// rate, never with pitch.
  String get pitch => '0%';

  @override
  bool operator ==(Object other) =>
      other is EgyptianSpeechConfig &&
      other.voice == voice &&
      other.pace == pace &&
      other.prosody == prosody;

  @override
  int get hashCode => Object.hash(voice, pace, prosody);

  @override
  String toString() =>
      'EgyptianSpeechConfig(${voice.azureId}, ${pace.name}, ${prosody.name})';
}
