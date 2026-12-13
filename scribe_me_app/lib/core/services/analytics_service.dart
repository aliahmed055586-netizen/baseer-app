import 'app_logger.dart';

/// Product analytics facade (the studied app uses a hosted vendor SDK; this build
/// keeps the same event vocabulary but records locally — swap `_sink` for a real
/// vendor SDK without touching call sites).
class AnalyticsService {
  AnalyticsService();

  final Map<String, int> _counters = <String, int>{};
  final List<MapEntry<String, Map<String, dynamic>>> _recent = [];

  /// Canonical event names recovered from the studied app's analytics surface.
  static const String aboutUsClicked = 'about_us_clicked';
  static const String addPersonClicked = 'add_person_button_clicked';
  static const String addVideoLinkClicked = 'add_video_link_clicked';
  static const String askAiClicked = 'ask_ai_clicked';
  static const String bottomNavTabClicked = 'bottom_nav_tab_clicked';
  static const String cameraPhotoTaken = 'camera_photo_taken';
  static const String cameraRecordingStarted = 'camera_recording_started';
  static const String cameraSwitched = 'camera_switched';
  static const String changePasswordClicked = 'change_password_clicked';
  static const String chatOnboardingShown = 'chat_onboarding_shown';
  static const String copyFileClicked = 'copy_file_clicked';
  static const String deleteAccountClicked = 'delete_account_clicked';
  static const String endLiveClicked = 'end_live_clicked';
  static const String facebookLinkClicked = 'facebook_link_clicked';
  static const String flashToggleClicked = 'flash_toggle_clicked';
  static const String forceUpdateButtonClicked = 'force_update_button_clicked';
  static const String forceUpdateDialogShown = 'force_update_dialog_shown';
  static const String forgotPasswordLinkClicked = 'forgot_password_link_clicked';
  static const String forgotPasswordSendClicked = 'forgot_password_send_clicked';
  static const String glassesAllSetShown = 'meta_glasses_all_set_shown';
  static const String goLiveClicked = 'go_live_clicked';
  static const String homeOnboardingShown = 'home_onboarding_shown';
  static const String howToUseHomeClicked = 'how_to_use_home_clicked';
  static const String howToUseLiveAssistClicked = 'how_to_use_live_assist_clicked';
  static const String howToUseSnapClicked = 'how_to_use_snap_nscribe_clicked';
  static const String instagramLinkClicked = 'instagram_link_clicked';
  static const String imageDescriptionStarted = 'image_description_started';
  static const String liveAssistOnboardingShown = 'live_assist_onboarding_shown';
  static const String loginButtonClicked = 'login_button_clicked';
  static const String logoutClicked = 'logout_clicked';
  static const String manageProfileClicked = 'manage_profile_clicked';
  static const String micToggleClicked = 'mic_toggle_clicked';
  static const String narratedVideoPlayClicked = 'narrated_video_play_clicked';
  static const String onboardingCompleted = 'onboarding_completed';
  static const String onboardingLanguageScreenShown = 'onboarding_language_screen_shown';
  static const String sessionRecoveryScreenViewed = 'session_recovery_screen_viewed';
  static const String walkingModeToggled = 'walking_mode_toggled';
  static const String signUpButtonClicked = 'signup_button_clicked';
  static const String versionTapped = 'version_tapped';

  void track(String event, [Map<String, dynamic>? properties]) {
    _counters.update(event, (v) => v + 1, ifAbsent: () => 1);
    _recent.add(MapEntry(event, properties ?? const <String, dynamic>{}));
    if (_recent.length > 200) _recent.removeAt(0);
    AppLogger.instance.log('analytics', '$event ${properties ?? ''}');
  }

  void identify(String userId, {Map<String, dynamic>? traits}) {
    AppLogger.instance.log('analytics', 'identify user=$userId traits=${traits ?? {}}');
  }

  void screen(String name) => track('screen_viewed', {'screen': name});

  void setUserProperty(String key, Object value) =>
      AppLogger.instance.log('analytics', 'user_property $key=$value');

  /// Event counters surfaced by the in-app developer console.
  Map<String, int> get counters => Map<String, int>.unmodifiable(_counters);

  List<MapEntry<String, Map<String, dynamic>>> get recent =>
      List<MapEntry<String, Map<String, dynamic>>>.unmodifiable(_recent);
}
