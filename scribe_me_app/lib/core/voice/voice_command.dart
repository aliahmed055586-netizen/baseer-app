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
      'ارجع للرئيسية', 'افتح الرئيسية', 'وديني للرئيسية', 'رجعني للرئيسية', 'روح الرئيسية', 'افتح الهوم', 'الصفحة الرئيسية', 'الرئيسية', 'الهوم', 'home',
      'go home', 'main screen',
    ],
    VoiceCommandType.goLive: [
      'افتح الكاميرا المباشرة', 'الكاميرا المباشرة', 'جو لايف', 'المساعد المباشر',
      'شغل المساعد', 'افتح اللايف', 'شغل الكاميرا المباشرة', 'افتح المساعد المباشر', 'go live', 'live assist',
    ],
    VoiceCommandType.goScan: [
      'افتح المسح', 'صور واقرأ', 'صور و اقرا', 'قراءة صورة', 'افتح الكاميرا', 'المسح',
      'scan', 'snap and scribe',
    ],
    VoiceCommandType.goHistory: [
      'افتح الملفات', 'السجل', 'المستندات', 'الملفات', 'سجل الملفات', 'history',
      'file history', 'documents',
    ],
    VoiceCommandType.goSettings: ['وديني للاعدادات', 'افتح الإعدادات', 'الإعدادات', 'settings', 'افتح الاعدادات'],
    VoiceCommandType.goProfile: ['وديني لحسابي', 'افتح حسابي', 'حسابي', 'الملف الشخصي', 'profile'],
    VoiceCommandType.pickDocument: [
      'افتح كتاب', 'افتح الكتاب', 'اختار كتاب', 'افتح ملف', 'اختار ملف', 'افتحلي ملف', 'ارفع ملف', 'ارفع مستند', 'اختر ملف', 'اختر مستند', 'افتح مستند', 'اختر pdf',
      'ارفع pdf', 'pick file', 'open document',
    ],
    VoiceCommandType.pickImage: ['اختار صورة', 'اختار صوره من المعرض', 'ارفع صورة', 'اختر صورة', 'افتح الصورة', 'صور', 'pick image'],
    VoiceCommandType.read: [
      'اقرأ المستند', 'اقرأ الملف', 'ابدأ القراءة', 'اقرأ النص', 'اقرأ', 'اقرا',
      'اقرا لي', 'اقريلي', 'اقراهولي', 'اقراهالي', 'اقرالي', 'اقرألي', 'اقرأ لي', 'كمل قراءة', 'اقرا لي',
      'read the document', 'start reading', 'read it',
    ],
    VoiceCommandType.summarize: [
      'لخص', 'لخّص', 'لخصلي', 'لخص لي', 'لخصلي الملف', 'لخص الملف', 'لخّص الملف',
      'لخص المستند', 'لخّص المستند', 'ملخص', ' الملخص', 'قولي الملخص', 'قوللي الملخص',
      'تلخيص', 'لخصه', 'summarize', 'summarise', 'summary',
    ],
    VoiceCommandType.nextPage: ['الصفحة اللي بعديها', 'الصفحة اللي بعدها', 'الصفحة الجاية', 'الصفحة التالية', 'التالي', 'الصفحه التاليه', 'next page'],
    VoiceCommandType.previousPage: [
      'الصفحة اللي قبلها', 'الصفحة اللي فاتت', 'الصفحة السابقة', 'السابق', 'الصفحه السابقه', 'previous page',
    ],
    VoiceCommandType.stop: [
      'توقف', 'وقف', 'اسكت', 'قف', 'ستوب', 'اهدأ', 'بس', 'stop', 'quiet', 'silence',
    ],
    VoiceCommandType.resume: ['كمل', 'استمر', 'تابع', 'رجع', 'continue', 'resume'],
  };

  // Precompute once rather than re-normalising and sorting every phrase
  // on the UI isolate after each recognition result.
  static final _commands = {
    for (final entry in phrases.entries)
      entry.key: entry.value.map(VoiceIntentParser.normalize).toSet().toList()
        ..sort((a, b) => b.length.compareTo(a.length)),
  };

  /// Longest phrases win: "الصفحة التالية" must not be read as a bare "التالي"
  /// match against a different command, and "افتح الكاميرا المباشرة" must beat
  /// "افتح الكاميرا" (scan).
  /// Physical pages are one-based. -1 denotes the last page, not an index.
  static int? pageNumber(String transcript){
    final text=VoiceIntentParser.withoutWake(transcript).replaceAllMapped(RegExp('[٠-٩]'),(m)=>'${m[0]!.codeUnitAt(0)-0x660}');
    final command=text.replaceFirst(RegExp(r'^(?:روح|روحلي|افتح|اقرا|اقرالي|انتقل|go to|read) (?:الي |ل)?'),'');
    if(['اخر صفحه','الصفحه الاخيره','last page'].contains(command))return -1;
    if(['اول صفحه','first page'].contains(command))return 1;
    final match=RegExp(r'^(?:الصفحه|لصفحه|صفحه|page) (?:رقم )?(.+)$').firstMatch(command);
    if(match==null)return null;
    final number=match.group(1)!;
    if(RegExp(r'^\d{1,6}$').hasMatch(number))return int.parse(number);
    const words={'الاولي':1,'واحد':1,'التانيه':2,'الثانيه':2,'اتنين':2,'التالته':3,'الثالثه':3,'تلاته':3,
      'الرابعه':4,'اربعه':4,'الخامسه':5,'خمسه':5,'السادسه':6,'سته':6,'السابعه':7,'سبعه':7,
      'التامنه':8,'الثامنه':8,'تمانيه':8,'التاسعه':9,'تسعه':9,'العاشره':10,'عشره':10};
    return words[number];
  }

  static bool prepareBook(String transcript)=>const ['جهز الكتاب كامل','جهز الكتاب','جهز المستند كامل','prepare book'].contains(VoiceIntentParser.withoutWake(transcript));

  static VoiceCommand parse(String transcript) {
    final text = VoiceIntentParser.normalize(transcript);
    if (text.isEmpty) {
      return VoiceCommand(type: VoiceCommandType.question, transcript: transcript);
    }

    if(pageNumber(text)!=null || prepareBook(text))return VoiceCommand(type:VoiceCommandType.read, transcript:transcript);
    // Command-priority order matters more than phrase length for the ambiguous
    // pairs, so the table order is the order of precedence.
    final padded = ' $text ';
    for (final entry in _commands.entries) {
      if (entry.key == VoiceCommandType.stop && !VoiceIntentParser.isUrgentStop(text)) continue;
      for (final phrase in entry.value) {
        if (padded.contains(' $phrase ')) {
          return VoiceCommand(type: entry.key, transcript: transcript);
        }
      }
    }
    return VoiceCommand(type: VoiceCommandType.question, transcript: transcript);
  }
}
