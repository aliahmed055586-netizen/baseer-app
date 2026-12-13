/*
 * Runtime configuration: environment mode, base URLs, feature flags.
 *
 * Three modes (switchable at runtime from the PIN-gated Dev Console, F15):
 *   mock — fully local simulation, no network. Default on fresh install so every
 *          screen and flow works out of the box.
 *   dev  — https://backend-dev... contract equivalent (self-hosted dev server)
 *   prod — production contract
 */
enum AppMode { mock, dev, prod }

class AppConfig {
  AppConfig._();

  // ------------------------------------------------------------------ identity
  static const String appName = 'Baseer';
  static const String packageId = 'com.scribe_me.app';

  /// PIN that unlocks the Dev Console (F15). Displayed in README_BUILD.md.
  static const String devConsolePin = '246810';

  // ------------------------------------------------------------------ endpoints
  static const String prodBaseUrl = 'https://api.scribeme.local/api/';
  static const String devBaseUrl = 'https://api-dev.scribeme.local/api/';

  /// Static app key sent as X-API-KEY on every request (mirrors the studied contract).
  static const String apiKey = 'scribe_me_app_public_key_v1';

  /// LiveKit (realtime media plane) endpoints.
  static const String prodLiveKitWs = 'wss://livekit.scribeme.local';
  static const String devLiveKitWs = 'wss://livekit-dev.scribeme.local';

  // ------------------------------------------------------------------ defaults
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 30);

  /// Free-tier limits (server is authoritative in prod; enforced locally in mock).
  static const int freeFilesPerMonth = 25;
  static const int freePhotosPerBatch = 3;
  static const int premiumPhotosPerBatch = 6;
  static const int freeLiveAssistMinutes = 30;
  static const int premiumLiveAssistMinutes = 300;
  static const int maxLiveAssistMinutes = 600;

  // ------------------------------------------------------------------ flags
  static const bool enableVerboseNetworkLogs = true;
  static const bool enableHapticsByDefault = true;
  static const bool enableProcessingSoundByDefault = true;

  /// Languages offered for AI output (separate from UI language).
  static const List<Map<String, String>> aiLanguages = [
    {'code': 'en', 'label': 'English'},
    {'code': 'ar', 'label': 'العربية'},
    {'code': 'fr', 'label': 'Français'},
    {'code': 'es', 'label': 'Español'},
    {'code': 'de', 'label': 'Deutsch'},
  ];

  /// Voice-response speed presets shown in Live Assist personalisation.
  static const List<String> responseSpeeds = ['default', 'fast', 'very_fast'];

  /// AI personality presets.
  static const List<String> personalities = [
    'default',
    'chatty',
    'funny',
    'serious',
    'professional',
  ];
}
