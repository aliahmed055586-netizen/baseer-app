import 'package:flutter/foundation.dart' show kDebugMode;

enum AppMode { mock, dev, prod }

class AppConfig {
  AppConfig._();

  // ------------------------------------------------------------------ identity
  static const previewTitle = 'Baseer  •  1.4.3';
  static const plusPreview = bool.fromEnvironment('BASEER_PLUS');
  static const String appName = 'Baseer';
  static const String packageId = 'com.scribe_me.app';

  /// PIN that unlocks the Dev Console (F15). Displayed in README_BUILD.md.
  static const String devConsolePin = '246810';

  // ------------------------------------------------------------------ endpoints
  // No preference or PIN can enable a simulated backend in a real build.
  static const _requested = String.fromEnvironment('BASEER_MODE');
  static const demo = kDebugMode && _requested == 'mock';
  static const mode = demo
      ? AppMode.mock
      : kDebugMode && _requested == 'dev'
      ? AppMode.dev
      : AppMode.prod;
  static const prodBaseUrl = String.fromEnvironment('BASEER_API_URL');
  static const devBaseUrl = String.fromEnvironment('BASEER_DEV_API_URL');
  static const apiUrl = mode == AppMode.dev ? devBaseUrl : prodBaseUrl;
  static const accounts = !demo && (!kDebugMode || (_requested != 'offline' && apiUrl == ''));
  static bool get standalone => !demo && !accounts && !validBackend(apiUrl);
  static bool get localMedia => standalone || accounts;

  static bool validBackend(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }

  /// Static app key sent as X-API-KEY on every request (mirrors the studied contract).
  static const String apiKey = 'scribe_me_app_public_key_v1';

  /// LiveKit (realtime media plane) endpoints.
  static const String prodLiveKitWs = String.fromEnvironment(
    'BASEER_LIVEKIT_URL',
  );
  static const String devLiveKitWs = String.fromEnvironment(
    'BASEER_DEV_LIVEKIT_URL',
  );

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
