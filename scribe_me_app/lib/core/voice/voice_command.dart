import '../services/voice_intent.dart';

/// Everything a spoken phrase can ask the app to do, app-wide.
enum VoiceCommandType {
  goHome,
  goLive,
  goScan,
  goHistory,
  goSettings,
  goProfile,

  /// Open the file picker for a document.
  pickDocument,

  /// Open the image picker / camera.
  pickImage,

  /// Read the loaded document aloud.
  read,

  /// Summarise the loaded document ("لخّصلي الملف") — the second thing anyone asks
  /// for after reading, and the one that used to need a model round trip.
  summarize,
  nextPage,
  previousPage,

  /// Silence the assistant anywhere in the app.
  stop,

  /// Resume reading/narration.
  resume,

  /// Anything else: a question answered from the loaded document or the frame.
  question,
}

class VoiceCommand {
  const VoiceCommand({required this.type, required this.transcript});

  final VoiceCommandType type;
  final String transcript;

  /// True for commands that change which screen the user is on.
  bool get isNavigation => switch (type) {
        VoiceCommandType.goHome ||
        VoiceCommandType.goLive ||
        VoiceCommandType.goScan ||
        VoiceCommandType.goHistory ||
        VoiceCommandType.goSettings ||
        VoiceCommandType.goProfile =>
          true,
        _ => false,
      };

  /// Tab index in the shell for navigation commands, null otherwise.
  int? get tabIndex => switch (type) {
        VoiceCommandType.goHome => 0,
        VoiceCommandType.goScan => 1,
        VoiceCommandType.goLive => 2,
        VoiceCommandType.goProfile => 3,
        _ => null,
      };

  @override
  String toString() => 'VoiceCommand(${type.name}, "$transcript")';
}

/// Turns a recognised phrase into an app-wide command.
///
/// Pure and static: the command set is the contract between the microphone and
/// every screen, so it has to be testable without a recogniser. Matching reuses
/// [VoiceIntentParser.normalize] so the same spelling variants that Trip up Arabic
/// recognisers are handled once, in one place.
class AppVoiceParser {
  AppVoiceParser._();

  /// Checked in order: navigation first (most specific), then document actions,
  /// then stop/resume, and anything left is a question.
  static const Map<VoiceCommandType, List<String>> phrases = {
    VoiceCommandType.goHome: [
      'روح الرئيسية', 'افتح الهوم', 'الصفحة الرئيسية', 'الرئيسية', 'الهوم', 'home',
      'go home', 'main screen',
    ],
    VoiceCommandType.goLive: [
      'افتح الكاميرا المباشرة', 'الكاميرا المباشرة', 'جو لايف', 'المساعد المباشر',
      'افتح المساعد المباشر', 'go live', 'live assist',
    ],
    VoiceCommandType.goScan: [
      'افتح المسح', 'صور واقرأ', 'صور و اقرا', 'قراءة صورة', 'افتح الكاميرا', 'المسح',
      'scan', 'snap and scribe',
    ],
    VoiceCommandType.goHistory: [
      'افتح الملفات', 'السجل', 'المستندات', 'الملفات', 'سجل الملفات', 'history',
      'file history', 'documents',
    ],
    VoiceCommandType.goSettings: ['افتح الإعدادات', 'الإعدادات', 'settings', 'افتح الاعدادات'],
    VoiceCommandType.goProfile: ['افتح حسابي', 'حسابي', 'الملف الشخصي', 'profile'],
    VoiceCommandType.pickDocument: [
      'ارفع ملف', 'ارفع مستند', 'اختر ملف', 'اختر مستند', 'افتح مستند', 'اختر pdf',
      'ارفع pdf', 'pick file', 'open document',
    ],
    VoiceCommandType.pickImage: ['ارفع صورة', 'اختر صورة', 'افتح الصورة', 'صور', 'pick image'],
    VoiceCommandType.read: [
      'اقرأ المستند', 'اقرأ الملف', 'ابدأ القراءة', 'اقرأ النص', 'اقرأ', 'اقرا',
      'اقرالي', 'اقرألي', 'اقرأ لي', 'كمل قراءة', 'اقرا لي',
      'read the document', 'start reading', 'read it',
    ],
    VoiceCommandType.summarize: [
      'لخص', 'لخّص', 'لخصلي', 'لخص لي', 'لخصلي الملف', 'لخص الملف', 'لخّص الملف',
      'لخص المستند', 'لخّص المستند', 'ملخص', ' الملخص', 'قولي الملخص', 'قوللي الملخص',
      'تلخيص', 'لخصه', 'summarize', 'summarise', 'summary',
    ],
    VoiceCommandType.nextPage: ['الصفحة التالية', 'التالي', 'الصفحه التاليه', 'next page'],
    VoiceCommandType.previousPage: [
      'الصفحة السابقة', 'السابق', 'الصفحه السابقه', 'previous page',
    ],
    VoiceCommandType.stop: [
      'توقف', 'وقف', 'اسكت', 'قف', 'ستوب', 'اهدأ', 'بس', 'stop', 'quiet', 'silence',
    ],
    VoiceCommandType.resume: ['كمل', 'استمر', 'تابع', 'رجع', 'continue', 'resume'],
  };

  /// True when [text] contains [phrase] as a whole word-ish unit, so "من فضلك
  /// روح الرئيسية" matches without "الرئيسية" alone swallowing the phrase.
  static bool _matches(String text, String phrase) {
    final needle = VoiceIntentParser.normalize(phrase);
    if (needle.isEmpty) return false;
    return text == needle ||
        text.startsWith('$needle ') ||
        text.endsWith(' $needle') ||
        text.contains(' $needle ');
  }

  /// Longest phrases win: "الصفحة التالية" must not be read as a bare "التالي"
  /// match against a different command, and "افتح الكاميرا المباشرة" must beat
  /// "افتح الكاميرا" (scan).
  static VoiceCommand parse(String transcript) {
    final text = VoiceIntentParser.normalize(transcript);
    if (text.isEmpty) {
      return VoiceCommand(type: VoiceCommandType.question, transcript: transcript);
    }

    // Command-priority order matters more than phrase length for the ambiguous
    // pairs, so the table order is the order of precedence.
    for (final entry in phrases.entries) {
      // Within a command, the longest phrase is the most specific.
      final sorted = [...entry.value]
        ..sort((a, b) => VoiceIntentParser.normalize(b).length -
            VoiceIntentParser.normalize(a).length);
      for (final phrase in sorted) {
        if (_matches(text, phrase)) {
          return VoiceCommand(type: entry.key, transcript: transcript);
        }
      }
    }
    return VoiceCommand(type: VoiceCommandType.question, transcript: transcript);
  }
}
