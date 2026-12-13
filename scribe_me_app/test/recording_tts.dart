import 'package:scribe_me_app/core/services/tts_service.dart';

/// Capture actual narration requests without a platform voice engine or logs.
class RecordingTts extends TtsService {
  final arabic = <String>[];

  @override
  Future<bool> speakWhileCurrent(
    String text, {
    String? localeCode,
    bool Function()? valid,
    bool localOnly = false,
    bool liveScene = false,
  }) async {
    if (valid?.call() == false) return false;
    if (localeCode?.startsWith('ar') == true) arabic.add(text);
    return true;
  }
}
