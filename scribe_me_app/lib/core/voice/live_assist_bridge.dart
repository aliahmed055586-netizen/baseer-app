/// Lets app-wide features drive Live Assist without a core → feature dependency.
///
/// The Live Assist cubit is created by that tab's own `BlocProvider`, so nothing
/// above it can reach it. The tab lives inside the shell's `IndexedStack`, which
/// keeps every tab mounted — so these handlers are registered as soon as the shell
/// exists, even while another tab is on screen.
class LiveAssistBridge {
  /// Turn Walking & Hazard Mode on/off. Wired by the Live Assist screen.
  Future<void> Function(bool enabled)? walkingMode;

  /// Answer a question from the current camera frame. Wired by the Live Assist
  /// screen (it owns the frame grabber and the vision service).
  Future<void> Function(String question)? askVision;

  /// Reports the current Walking Mode state, so the AI is told the truth about the
  /// app instead of inferring it.
  bool Function()? walkingModeActive;

  /// A phrase for the live session to route itself: read the text in view, describe
  /// the scene, or answer the user's question from the current frame.
  Future<void> Function(String transcript)? onSpokenText;

  /// Silence now: stop talking, drop the in-flight vision request and pause
  /// automatic narration.
  Future<void> Function()? onStopSpoken;

  /// True while the app-wide recogniser owns the microphone, in which case the
  /// session must not open a second recogniser on it.
  bool Function()? globalMicOwns;

  /// True while the Live Assist tab is the visible one. Used so a voice command
  /// from another tab ("اشرح") can answer from a *running* camera without
  /// silently switching the camera on behind the user's back.
  bool Function()? tabVisible;

  /// Toggles the app-wide microphone and reports the new state. Returns null when
  /// the session is running its own recogniser instead.
  Future<bool> Function()? toggleGlobalListening;

  /// Starts a live session if none is running. Wired by the Live Assist
  /// screen; used by the wake-word path ("يا بصير" with the screen off must
  /// land in a running description, not on a start button the user cannot see).
  Future<void> Function()? startSession;

  bool get attached => walkingMode != null;

  void attach({
    required Future<void> Function(bool enabled) walkingMode,
    required Future<void> Function(String question) askVision,
    required bool Function() walkingModeActive,
    Future<void> Function(String transcript)? onSpokenText,
    Future<void> Function()? onStopSpoken,
    bool Function()? globalMicOwns,
    bool Function()? tabVisible,
    Future<bool> Function()? toggleGlobalListening,
    Future<void> Function()? startSession,
  }) {
    this.walkingMode = walkingMode;
    this.askVision = askVision;
    this.walkingModeActive = walkingModeActive;
    this.onSpokenText = onSpokenText;
    this.onStopSpoken = onStopSpoken;
    this.globalMicOwns = globalMicOwns;
    this.tabVisible = tabVisible;
    this.toggleGlobalListening = toggleGlobalListening;
    this.startSession = startSession;
  }

  void detach() {
    walkingMode = null;
    askVision = null;
    walkingModeActive = null;
    onSpokenText = null;
    onStopSpoken = null;
    globalMicOwns = null;
    tabVisible = null;
    toggleGlobalListening = null;
    startSession = null;
  }
}
