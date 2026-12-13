import 'package:permission_handler/permission_handler.dart';

import '../error/failures.dart';
import 'app_logger.dart';

/// Permission orchestration with a platform seam so the same call sites work in
/// widget tests (where `permission_handler` is absent).
class PermissionService {
  PermissionService();

  Future<bool> ensureMicrophone() => _ensure(Permission.microphone, 'microphone_permission');

  Future<bool> ensureCamera() => _ensure(Permission.camera, 'camera_permission');

  Future<bool> ensurePhotos() async {
    final photos = await _status(Permission.photos);
    if (photos.isGranted || photos.isLimited) return true;
    final storage = await _status(Permission.storage);
    if (storage.isGranted) return true;
    final results = await _request([Permission.photos, Permission.storage]);
    return results.values.any((s) => s.isGranted || s.isLimited);
  }

  Future<bool> ensureNotifications() => _ensure(Permission.notification, 'notification_permission');

  Future<bool> ensureLocation() => _ensure(Permission.locationWhenInUse, 'location_permission');

  Future<bool> ensureBluetoothForGlasses() async {
    final results = await _request([
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
    ]);
    return results.values.every((s) => s.isGranted);
  }

  /// True when the user permanently denied (must route to app settings).
  Future<bool> isPermanentlyDenied(Permission permission) async {
    final status = await _status(permission);
    return status.isPermanentlyDenied;
  }

  Future<bool> openSettings() => openAppSettings();

  Future<bool> _ensure(Permission permission, String label) async {
    final status = await _status(permission);
    if (status.isGranted || status.isLimited) return true;
    final requested = await _request([permission]);
    final granted = requested[permission]?.isGranted ?? false;
    AppLogger.instance.log('permission', '$label granted=$granted');
    return granted;
  }

  Future<PermissionStatus> _status(Permission permission) async {
    try {
      return await permission.status;
    } on Object catch (e) {
      AppLogger.instance.log('permission', 'status($permission) unavailable: $e');
      return PermissionStatus.granted;
    }
  }

  Future<Map<Permission, PermissionStatus>> _request(List<Permission> permissions) async {
    try {
      return await permissions.request();
    } on Object catch (e) {
      AppLogger.instance.log('permission', 'request unavailable: $e');
      return {for (final p in permissions) p: PermissionStatus.granted};
    }
  }

  /// Throwing variant for flows that must hard-stop without the permission.
  Future<void> require(Permission permission, String message) async {
    final status = await _status(permission);
    if (!status.isGranted && !status.isLimited) {
      final requested = await _request([permission]);
      if (!(requested[permission]?.isGranted ?? false)) {
        throw PermissionFailure(message, code: 'PERMISSION_DENIED');
      }
    }
  }
}
