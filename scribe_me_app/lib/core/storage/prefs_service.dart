import 'package:shared_preferences/shared_preferences.dart';

/// Non-sensitive UI preferences (theme, languages, onboarding flags, haptics…).
class PrefsService {
  PrefsService(this._prefs);

  final SharedPreferences _prefs;

  static Future<PrefsService> create() async =>
      PrefsService(await SharedPreferences.getInstance());

  // keys
  static const String _kThemeMode = 'theme_mode';
  static const String _kAppLanguage = 'app_language';
  static const String _kDescriptionLanguage = 'image_description_language';
  static const String _kHaptics = 'haptic_feedback';
  static const String _kProcessingSound = 'sound_processing';
  static const String _kDevMode = 'dev_mode_active';
  static const String _kServerMode = 'dev_server_mode';
  static const String _kCameraMode = 'camera_last_capture_mode';
  static const String _kOnboardingDone = 'onboarding_completed';
  static const String _kHomeOnboarding = 'home_onboarding_shown';
  static const String _kChatOnboarding = 'chat_onboarding_shown';
  static const String _kLiveAssistOnboarding = 'live_assist_onboarding_shown';
  static const String _kSnapOnboarding = 'snap_onboarding_shown';
  static const String _kUpgradeOnboarding = 'upgrade_onboarding_shown';
  static const String _kGlassesAllSetShown = 'meta_glasses_all_set_shown';
  static const String _kFaceConsent = 'face_recognition_consent';
  static const String _kAiName = 'ai_name';
  static const String _kAiPersonality = 'ai_personality';
  static const String _kPreferredName = 'preferred_name';
  static const String _kResponseSpeed = 'response_speed';
  static const String _kLiveAssistVoiceId = 'voice_id';
  static const String _kLiveAssistAudio = 'live_assist_audio';
  static const String _kLiveAssistNarration = 'live_assist_narration_language';
  static const String _kVisionProvider = 'vision_provider';
  static const String _kVibrationAlerts = 'vibration_alerts';
  static const String _kVoiceUiGuidance = 'voice_ui_guidance';
  static const String _kGlobalVoice = 'global_voice';
  static const String _kDetectorConfidence = 'detector_confidence';
  static const String _kWakeWord = 'wake_word_enabled';
  static const String _kOverlayBubble = 'overlay_bubble_enabled';

  /// Egyptian neural voice preferences (azure TTS path).
  static const String _kEgyptianVoice = 'egyptian_voice';
  static const String _kEgyptianPace = 'egyptian_pace';
  static const String _kEgyptianProsody = 'egyptian_prosody';

  /// Light is the product's primary look; dark stays available in Settings.
  String get themeMode => _prefs.getString(_kThemeMode) ?? 'light';
  Future<void> setThemeMode(String value) => _prefs.setString(_kThemeMode, value);

  String get appLanguage => _prefs.getString(_kAppLanguage) ?? 'en';
  Future<void> setAppLanguage(String value) => _prefs.setString(_kAppLanguage, value);

  String get descriptionLanguage => _prefs.getString(_kDescriptionLanguage) ?? 'en';
  Future<void> setDescriptionLanguage(String v) => _prefs.setString(_kDescriptionLanguage, v);

  bool get haptics => _prefs.getBool(_kHaptics) ?? true;
  Future<void> setHaptics(bool v) => _prefs.setBool(_kHaptics, v);

  bool get processingSound => _prefs.getBool(_kProcessingSound) ?? true;
  Future<void> setProcessingSound(bool v) => _prefs.setBool(_kProcessingSound, v);

  bool get devModeActive => _prefs.getBool(_kDevMode) ?? false;
  Future<void> setDevModeActive(bool v) => _prefs.setBool(_kDevMode, v);

  String get serverMode => _prefs.getString(_kServerMode) ?? 'mock';
  Future<void> setServerMode(String v) => _prefs.setString(_kServerMode, v);

  String get cameraMode => _prefs.getString(_kCameraMode) ?? 'photo';
  Future<void> setCameraMode(String v) => _prefs.setString(_kCameraMode, v);

  bool flag(String key) => _prefs.getBool(key) ?? false;
  Future<void> setFlag(String key, bool value) => _prefs.setBool(key, value);

  bool get onboardingDone => flag(_kOnboardingDone);
  Future<void> completeOnboarding() => setFlag(_kOnboardingDone, true);

  bool get homeOnboardingShown => flag(_kHomeOnboarding);
  Future<void> markHomeOnboarding() => setFlag(_kHomeOnboarding, true);

  bool get chatOnboardingShown => flag(_kChatOnboarding);
  Future<void> markChatOnboarding() => setFlag(_kChatOnboarding, true);

  bool get liveAssistOnboardingShown => flag(_kLiveAssistOnboarding);
  Future<void> markLiveAssistOnboarding() => setFlag(_kLiveAssistOnboarding, true);

  bool get snapOnboardingShown => flag(_kSnapOnboarding);
  Future<void> markSnapOnboarding() => setFlag(_kSnapOnboarding, true);

  bool get upgradeOnboardingShown => flag(_kUpgradeOnboarding);
  Future<void> markUpgradeOnboarding() => setFlag(_kUpgradeOnboarding, true);

  bool get glassesAllSetShown => flag(_kGlassesAllSetShown);
  Future<void> markGlassesAllSet() => setFlag(_kGlassesAllSetShown, true);

  bool get faceConsentGiven => flag(_kFaceConsent);
  Future<void> setFaceConsent(bool v) => setFlag(_kFaceConsent, v);

  String get aiName => _prefs.getString(_kAiName) ?? 'Nova';
  Future<void> setAiName(String v) => _prefs.setString(_kAiName, v);

  String get aiPersonality => _prefs.getString(_kAiPersonality) ?? 'default';
  Future<void> setAiPersonality(String v) => _prefs.setString(_kAiPersonality, v);

  String get preferredName => _prefs.getString(_kPreferredName) ?? '';
  Future<void> setPreferredName(String v) => _prefs.setString(_kPreferredName, v);

  String get responseSpeed => _prefs.getString(_kResponseSpeed) ?? 'default';
  Future<void> setResponseSpeed(String v) => _prefs.setString(_kResponseSpeed, v);

  String? get voiceId => _prefs.getString(_kLiveAssistVoiceId);
  Future<void> setVoiceId(String v) => _prefs.setString(_kLiveAssistVoiceId, v);

  /// Narration language for Live Assist.
  ///
  /// Deliberately **Arabic by default**: this is a spoken assistant for blind
  /// users, and the spoken language must not silently follow the device locale —
  /// an English-locale phone was producing English descriptions and English TTS
  /// for an Arabic user. Picking a voice (e.g. Aria) or the in-app language
  /// picker overrides this.
  String get narrationLanguage =>
      _prefs.getString(_kLiveAssistNarration) ?? 'ar';
  Future<void> setNarrationLanguage(String v) =>
      _prefs.setString(_kLiveAssistNarration, v);

  /// Vision backend chosen in Settings (`auto` / `gemini` / `onDevice`).
  String get visionProvider => _prefs.getString(_kVisionProvider) ?? 'auto';
  Future<void> setVisionProvider(String value) =>
      _prefs.setString(_kVisionProvider, value);

  /// Hazard/confirmation vibration. On by default: for a blind user it is a
  /// safety channel, not a cosmetic touch-feedback setting.
  bool get vibrationAlerts => _prefs.getBool(_kVibrationAlerts) ?? true;
  Future<void> setVibrationAlerts(bool value) => _prefs.setBool(_kVibrationAlerts, value);

  /// Spoken UI guidance: controls and screens announce themselves. On by default —
  /// the app is built for blind users.
  bool get voiceUiGuidance => _prefs.getBool(_kVoiceUiGuidance) ?? true;
  Future<void> setVoiceUiGuidance(bool value) => _prefs.setBool(_kVoiceUiGuidance, value);

  /// Always-listening voice navigation across the whole app.
  bool get globalVoice => _prefs.getBool(_kGlobalVoice) ?? true;
  Future<void> setGlobalVoice(bool value) => _prefs.setBool(_kGlobalVoice, value);

  /// On-device detector confidence threshold (0.3–0.9). Lower = hears more,
  /// including false alarms; higher = quieter, surer detections.
  double get detectorConfidence => _prefs.getDouble(_kDetectorConfidence) ?? 0.45;
  Future<void> setDetectorConfidence(double value) =>
      _prefs.setDouble(_kDetectorConfidence, value);

  /// Wake word ("يا بصير") background service. Off by default until the user
  /// opts in: it keeps the microphone open, which costs battery and must be a
  /// conscious choice (mirrored to the native side for boot restart).
  bool get wakeWordEnabled => _prefs.getBool(_kWakeWord) ?? false;
  Future<void> setWakeWordEnabled(bool value) => _prefs.setBool(_kWakeWord, value);

  /// Floating Baseer bubble over other apps.
  bool get overlayBubbleEnabled => _prefs.getBool(_kOverlayBubble) ?? false;
  Future<void> setOverlayBubbleEnabled(bool value) =>
      _prefs.setBool(_kOverlayBubble, value);

  bool get liveAssistAudioEnabled => _prefs.getBool(_kLiveAssistAudio) ?? true;
  Future<void> setLiveAssistAudio(bool v) => _prefs.setBool(_kLiveAssistAudio, v);

  /// Egyptian neural voice choice (male/female), pace, and prosody.
  ///
  /// Defaults: male voice, slow pace, clear prosody. For a blind user in long
  /// sessions, "clear and unhurried" is the safer default than "fast".
  String get egyptianVoice => _prefs.getString(_kEgyptianVoice) ?? 'male';
  Future<void> setEgyptianVoice(String v) => _prefs.setString(_kEgyptianVoice, v);

  String get egyptianPace => _prefs.getString(_kEgyptianPace) ?? 'slow';
  Future<void> setEgyptianPace(String v) => _prefs.setString(_kEgyptianPace, v);

  String get egyptianProsody => _prefs.getString(_kEgyptianProsody) ?? 'clear';
  Future<void> setEgyptianProsody(String v) =>
      _prefs.setString(_kEgyptianProsody, v);

  Future<void> wipe() => _prefs.clear();
}
