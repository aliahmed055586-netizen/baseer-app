import 'package:equatable/equatable.dart';

/// Credentials returned by `livekit/token/` and consumed by LiveKitService.
class LiveKitCredentials extends Equatable {
  const LiveKitCredentials({
    required this.token,
    required this.url,
    required this.roomName,
    this.expiresInSeconds = 3600,
    this.simulated = false,
  });

  final String token;
  final String url;
  final String roomName;
  final int expiresInSeconds;

  /// True when the session is served by the local simulation (no SFU hop).
  final bool simulated;

  factory LiveKitCredentials.fromJson(Map<String, dynamic> json) => LiveKitCredentials(
        token: (json['token'] ?? '') as String,
        url: (json['url'] ?? '') as String,
        roomName: (json['room_name'] ?? json['room'] ?? '') as String,
        expiresInSeconds: (json['expires_in'] ?? 3600) as int,
        simulated: (json['simulated'] ?? false) as bool,
      );

  Map<String, dynamic> toJson() => {
        'token': token,
        'url': url,
        'room_name': roomName,
        'expires_in': expiresInSeconds,
        'simulated': simulated,
      };

  @override
  List<Object?> get props => [token, url, roomName, simulated];
}

/// `check-version/` payload driving the force-update gate (F14).
class VersionInfo extends Equatable {
  const VersionInfo({
    required this.latestVersion,
    required this.minSupportedVersion,
    required this.forceUpdate,
    this.message = '',
    this.storeUrl = '',
  });

  final String latestVersion;
  final String minSupportedVersion;
  final bool forceUpdate;
  final String message;
  final String storeUrl;

  factory VersionInfo.fromJson(Map<String, dynamic> json) => VersionInfo(
        latestVersion: (json['version_name'] ?? json['latest_version'] ?? '1.0.0') as String,
        minSupportedVersion: (json['min_supported_version'] ?? '1.0.0') as String,
        forceUpdate: (json['force_update'] ?? false) as bool,
        message: (json['message'] ?? '') as String,
        storeUrl: (json['store_url'] ?? '') as String,
      );

  Map<String, dynamic> toJson() => {
        'version_name': latestVersion,
        'min_supported_version': minSupportedVersion,
        'force_update': forceUpdate,
        'message': message,
        'store_url': storeUrl,
      };

  @override
  List<Object?> get props => [latestVersion, minSupportedVersion, forceUpdate];
}

/// Immutable launch-time/orientation metadata handed to the API on uploads.
class DeviceContext extends Equatable {
  const DeviceContext({
    required this.deviceId,
    this.model = '',
    this.osVersion = '',
    this.appVersion = '',
    this.timezone = '',
  });

  final String deviceId;
  final String model;
  final String osVersion;
  final String appVersion;
  final String timezone;

  Map<String, dynamic> toJson() => {
        'device_id': deviceId,
        'model': model,
        'os_version': osVersion,
        'app_version': appVersion,
        'timezone': timezone,
      };

  @override
  List<Object?> get props => [deviceId, model, osVersion, appVersion, timezone];
}
