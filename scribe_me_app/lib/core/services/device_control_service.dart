import 'dart:async';

import 'package:flutter/services.dart';

import 'app_logger.dart';

/// One tappable/visible element of the current Android window, as reported by
/// the accessibility service: enough for the UI to *speak* the screen and for
/// voice commands to find something by name ("دوس على إرسال").
class DeviceScreenNode {
  const DeviceScreenNode({
    required this.label,
    this.className = '',
    this.clickable = false,
    this.enabled = true,
    this.packageName = '',
  });

  /// Visible text, or the content description when the element has no text
  /// (icon buttons are only reachable by description).
  final String label;
  final String className;
  final bool clickable;
  final bool enabled;
  final String packageName;

  bool get isButtonLike => clickable || className.contains('Button');

  factory DeviceScreenNode.fromMap(Map<dynamic, dynamic> map) {
    final text = (map['text'] ?? '').toString().trim();
    final description = (map['description'] ?? '').toString().trim();
    return DeviceScreenNode(
      label: text.isNotEmpty ? text : description,
      className: (map['className'] ?? '').toString(),
      clickable: map['clickable'] == true,
      enabled: map['enabled'] != false,
      packageName: (map['packageName'] ?? '').toString(),
    );
  }
}

/// A stored notification, captured by the notification-listener service.
class DeviceNotification {
  const DeviceNotification({
    required this.title,
    required this.text,
    this.packageName = '',
    this.postTimeMs = 0,
  });

  final String title;
  final String text;
  final String packageName;
  final int postTimeMs;

  String get spokenLine {
    final body = title.isNotEmpty && text.isNotEmpty && title != text
        ? '$title: $text'
        : (text.isNotEmpty ? text : title);
    return body.trim();
  }

  factory DeviceNotification.fromMap(Map<dynamic, dynamic> map) {
    final time = map['postTime'];
    return DeviceNotification(
      title: (map['title'] ?? '').toString(),
      text: (map['text'] ?? '').toString(),
      packageName: (map['packageName'] ?? '').toString(),
      postTimeMs: time is num ? time.toInt() : 0,
    );
  }
}

/// Dart side of the phone-control layer (Kotlin `DeviceControlPlugin`).
///
/// Everything here is best-effort by contract: on a non-Android host, with the
/// accessibility service off, or with a permission missing, calls return
/// false/empty instead of throwing — the voice layer then tells the user what
/// to switch on rather than dying mid-sentence.
///
/// Channel: `com.scribe_me.device_control`, events `com.scribe_me.wake_events`
/// ('voice_unlock' when the wake word fired and the app was brought forward,
/// 'overlay_open' when the floating bubble was tapped).
class DeviceControlService {
  DeviceControlService({
    MethodChannel? channel,
    EventChannel? wakeChannel,
  })  : _channel = channel ?? const MethodChannel(_channelName),
        _wakeChannel = wakeChannel ?? const EventChannel(_wakeChannelName);

  static const String _channelName = 'com.scribe_me.device_control';
  static const String _wakeChannelName = 'com.scribe_me.wake_events';

  final MethodChannel _channel;
  final EventChannel _wakeChannel;

  Stream<String>? _wakeEvents;

  /// Fired when "يا بصير" is heard (or the bubble is tapped) while the app is
  /// in the background / the screen is locked: the shell navigates to Live
  /// Assist so the camera description starts without any touch.
  Stream<String> get wakeEvents => _wakeEvents ??= _wakeChannel
      .receiveBroadcastStream()
      .map((event) => event?.toString() ?? '')
      .where((event) => event.isNotEmpty);

  // ------------------------------------------------------------ status checks

  /// True when the Baseer accessibility service is enabled in system settings.
  Future<bool> isAccessibilityEnabled() async =>
      (await _invoke<bool>('isAccessibilityEnabled')) ?? false;

  /// True when Baseer may draw the floating bubble over other apps.
  Future<bool> canDrawOverlays() async =>
      (await _invoke<bool>('canDrawOverlays')) ?? false;

  /// True when the user granted notification-listener access to Baseer.
  Future<bool> isNotificationAccessEnabled() async =>
      (await _invoke<bool>('isNotificationAccessEnabled')) ?? false;

  /// True when the phone has a secure lock (PIN/password/pattern/biometric).
  /// Voice unlock can only dismiss the keyguard when this is false — Android
  /// forbids apps from bypassing a secure credential, by design.
  Future<bool> isDeviceSecure() async =>
      (await _invoke<bool>('isDeviceSecure')) ?? true;

  /// Package of the app currently in front, when the service can see it.
  Future<String?> getCurrentPackage() => _invoke<String>('getCurrentPackage');

  // ---------------------------------------------------------- settings screens

  Future<bool> openAccessibilitySettings() async =>
      (await _invoke<bool>('openAccessibilitySettings')) ?? false;

  Future<bool> openOverlaySettings() async =>
      (await _invoke<bool>('openOverlaySettings')) ?? false;

  Future<bool> openNotificationSettings() async =>
      (await _invoke<bool>('openNotificationSettings')) ?? false;

  /// System security settings, where the user removes/changes the lockscreen
  /// credential (the Baseer "no password" voice-unlock mode).
  Future<bool> openSecuritySettings() async =>
      (await _invoke<bool>('openSecuritySettings')) ?? false;

  /// Battery-optimisation exemption list, so OEM killers leave the wake-word
  /// service alone.
  Future<bool> openBatterySettings() async =>
      (await _invoke<bool>('openBatterySettings')) ?? false;

  // --------------------------------------------------------------- automation

  /// Visible elements of the current window (label + clickable), capped.
  Future<List<DeviceScreenNode>> getScreenNodes({int limit = 40}) async {
    final raw = await _invoke<List<dynamic>>(
      'getScreenNodes',
      {'limit': limit},
    );
    if (raw == null) return const [];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map(DeviceScreenNode.fromMap)
        .where((node) => node.label.isNotEmpty)
        .toList();
  }

  /// Finds an element by spoken name and taps it. True when something matching
  /// was found and activated.
  Future<bool> clickByText(String target) async =>
      (await _invoke<bool>('clickByText', {'target': target})) ?? false;

  /// Types [text] into the currently focused editable field.
  Future<bool> typeIntoFocused(String text) async =>
      (await _invoke<bool>('typeIntoFocused', {'text': text})) ?? false;

  /// back | home | recents | notifications | lockScreen
  Future<bool> globalAction(String action) async =>
      (await _invoke<bool>('globalAction', {'action': action})) ?? false;

  /// Opens an app by package name or spoken/Arabic label. Returns the package
  /// that was launched, or null when nothing matched.
  Future<String?> launchApp(String nameOrPackage) async {
    final result = await _invoke<dynamic>('launchApp', {'name': nameOrPackage});
    if (result is Map) {
      if (result['ok'] == true) {
        final pkg = (result['packageName'] ?? '').toString();
        return pkg.isEmpty ? nameOrPackage : pkg;
      }
      return null;
    }
    if (result is String && result.isNotEmpty && result != 'false') return result;
    return null;
  }

  /// wifi | bluetooth | torch | volumeUp | volumeDown | airplane.
  ///
  /// Returns a status word: 'done' (changed), 'opened_settings' (Android
  /// forbids toggling it directly, so the system panel was opened),
  /// 'unsupported' or 'failed'.
  Future<String> setSetting(String setting, bool enabled) async =>
      (await _invoke<String>(
        'setSetting',
        {'setting': setting, 'enabled': enabled},
      )) ??
      'unsupported';

  Future<bool> setTorch(bool on) async =>
      (await _invoke<bool>('setTorch', {'on': on})) ?? false;

  Future<bool> adjustVolume({required bool up}) async =>
      (await _invoke<bool>('adjustVolume', {'up': up})) ?? false;

  // -------------------------------------------------------------- notifications

  /// Notifications captured by the listener service, newest first.
  Future<List<DeviceNotification>> getRecentNotifications() async {
    final raw = await _invoke<List<dynamic>>('getRecentNotifications');
    if (raw == null) return const [];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map(DeviceNotification.fromMap)
        .where((n) => n.spokenLine.isNotEmpty)
        .toList();
  }

  // ----------------------------------------------------- wake word & bubble

  /// Starts the always-on "يا بصير" foreground service (microphone).
  Future<bool> startWakeWord() async =>
      (await _invoke<bool>('startWakeWord')) ?? false;

  Future<bool> stopWakeWord() async =>
      (await _invoke<bool>('stopWakeWord')) ?? false;

  Future<bool> isWakeWordRunning() async =>
      (await _invoke<bool>('isWakeWordRunning')) ?? false;

  /// Starts the floating Baseer bubble over other apps.
  Future<bool> startOverlay() async =>
      (await _invoke<bool>('startOverlay')) ?? false;

  Future<bool> stopOverlay() async =>
      (await _invoke<bool>('stopOverlay')) ?? false;

  Future<bool> isOverlayRunning() async =>
      (await _invoke<bool>('isOverlayRunning')) ?? false;

  /// A wake event that fired before Dart subscribed (cold start from the lock
  /// screen): consumed once by the shell on launch, null afterwards.
  Future<String?> getPendingWakeEvent() => _invoke<String>('getPendingWakeEvent');

  Future<T?> _invoke<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      AppLogger.instance.log(
        'device',
        'missing plugin $_channelName#$method (non-Android host)',
      );
      return null;
    } on PlatformException catch (e) {
      AppLogger.instance.log(
        'device',
        '$_channelName#$method failed: ${e.code} ${e.message}',
      );
      return null;
    }
  }
}
