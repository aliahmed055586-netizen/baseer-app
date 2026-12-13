/// REST surface of the Baseer backend contract (see API_AND_DATA.md).
/// Implemented by both the production Dio data sources and the local simulation.
class ApiEndpoints {
  ApiEndpoints._();

  // auth & account
  static const String login = 'users/auth/login/';
  static const String register = 'users/auth/register/';
  static const String logout = 'users/auth/logout/';
  static const String forgotPassword = 'users/auth/forgot-password/';
  static const String changePassword = 'users/auth/change-password/';
  static const String googleToken = 'auth/google/token/';

  // profile & personalisation
  static const String profile = 'users/users/profile/';
  static const String profileAge = 'users/users/profile/age/';
  static const String profileVoice = 'users/users/voice/';
  static const String profileLanguage = 'users/users/language/';
  static const String responseSpeed = 'users/users/response-speed/';
  static const String knownPersons = 'users/users/known-persons/';

  // document pipeline (Smart Scan)
  static const String extractTextFromPdf = 'extract_text_from_pdf/';
  static const String uploadPowerpoint = 'upload-powerpoint/';
  static const String history = 'history/';
  static const String historyUser = 'history/user/';
  static const String initializeChat = 'initialize-chat/';
  static const String chatStream = 'chat-stream/';

  // AI / media
  static const String describeMedia = 'describe-media/';
  static const String askAboutImage = 'ask-about-image/';
  static const String videoDescription = 'video-description/';
  static const String snapPrompts = 'snap-prompts/';
  static const String video = 'video/';

  // live assist / realtime
  static const String livekitToken = 'livekit/token/';
  static const String assistantVoices = 'assistant/voices/';
  static const String assistantOnboardingSpeech = 'assistant/onboarding-speech/';
  static const String liveAssistRecordings = 'live-assist/recordings/';

  // ops
  static const String checkVersion = 'check-version/';
  static const String onesignalRegister = 'onesignal/register/';
  static const String onesignalUnregister = 'onesignal/unregister/';
}
