import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/app_logger.dart';

/// Encrypted key/value store for credentials and session state.
/// Mirrors the recovered key names of the studied contract.
///
/// Every operation is failure-tolerant. The Android backend is Keystore-backed
/// (`encryptedSharedPreferences: true`), and on real hardware a Keystore read
/// can throw when the key no longer exists — app data restored from a backup, a
/// Keystore reset, or an OS upgrade. A throw during boot aborted `main()` before
/// `runApp`, which is indistinguishable from "the app will not open". Degrading
/// to "no cached value" keeps the app usable (the user logs in again) and leaves
/// a line in the dev-console log, so the failure is never silent.
class SecureStorageService {
  SecureStorageService([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;
  String namespace = '';
  int sessionVersion = 0;

  static const String _kAccess = 'access_token';
  static const String _kRefresh = 'refresh_token';
  static const String _kAuth = 'auth_token';
  static const String _kEmail = 'cached_email';
  static const String _kPassword = 'cached_password';
  static const String _kProfile = 'cached_profile';
  static const String _kUserId = 'user_id';
  static const String _kDeviceId = 'device_id';
  static const String _kCsrf = 'csrf_token';
  static const String _kRemember = 'remember_me';
  static const String _kSessionActive = 'session_active';
  static const String _kSessionPaused = 'session_paused';
  static const String _kSessionId = 'session_id';

  // ------------------------------------------------------------ guarded core

  Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: '$namespace$key');
    } on Object catch (e) {
      _warn('read', key, e);
      return null;
    }
  }

  Future<void> _write(String key, String value) async {
    try {
      await _storage.write(key: '$namespace$key', value: value);
    } on Object catch (e) {
      _warn('write', key, e);
    }
  }

  Future<void> _delete(String key) async {
    try {
      await _storage.delete(key: '$namespace$key');
    } on Object catch (e) {
      _warn('delete', key, e);
    }
  }

  void _warn(String op, String key, Object error) {
    AppLogger.instance.log('secure', '$op "$key" failed (keystore unavailable?): $error');
  }

  /// True when the store answered a probe read without throwing.
  Future<bool> get isAvailable async {
    try {
      await _storage.read(key: _kDeviceId);
      return true;
    } on Object catch (_) {
      return false;
    }
  }

  // ----------------------------------------------------------------- getters

  Future<String?> get accessToken => _read(_kAccess);
  Future<String?> get refreshToken => _read(_kRefresh);
  Future<String?> get csrfToken => _read(_kCsrf);
  Future<String?> get userId => _read(_kUserId);
  Future<String?> get deviceId => _read(_kDeviceId);
  Future<String?> get cachedEmail => _read(_kEmail);
  Future<String?> get cachedPassword => _read(_kPassword);
  Future<String?> get cachedProfile => _read(_kProfile);
  Future<bool> get rememberMe async => (await _read(_kRemember)) == 'true';

  // ----------------------------------------------------------------- setters

  Future<void> saveTokens({required String accessToken, String? refreshToken}) async {
    await _write(_kAccess, accessToken);
    if (refreshToken != null) {
      await _write(_kRefresh, refreshToken);
    }
  }

  Future<void> saveCsrfToken(String value) => _write(_kCsrf, value);
  Future<void> saveUserId(String value) => _write(_kUserId, value);
  Future<void> saveDeviceId(String value) => _write(_kDeviceId, value);
  Future<void> saveCachedProfile(String json) => _write(_kProfile, json);

  Future<void> saveCredentials({
    required String email,
    String? password,
    required bool remember,
  }) async {
    await _write(_kEmail, email);
    await _write(_kRemember, remember.toString());
    // Remove passwords saved by older builds. Only tokens can restore a session.
    await _delete(_kPassword);
  }

  Future<void> saveSessionState({
    required bool active,
    bool? paused,
    String? sessionId,
  }) async {
    await _write(_kSessionActive, active.toString());
    if (paused != null) await _write(_kSessionPaused, paused.toString());
    if (sessionId != null) await _write(_kSessionId, sessionId);
  }

  Future<bool> get sessionActive async => (await _read(_kSessionActive)) == 'true';
  Future<bool> get sessionPaused async => (await _read(_kSessionPaused)) == 'true';
  Future<String?> get sessionId => _read(_kSessionId);

  Future<void> clearSession() async {
    sessionVersion++;
    await _delete(_kEmail);
    await _delete(_kRemember);
    await _delete(_kUserId);
    await _delete(_kCsrf);
    await _delete(_kPassword);
    await _delete(_kAccess);
    await _delete(_kRefresh);
    await _delete(_kAuth);
    await _delete(_kSessionActive);
    await _delete(_kSessionPaused);
    await _delete(_kSessionId);
    await _delete(_kProfile);
  }

  Future<void> clearAll() async {
    try {
      await _storage.deleteAll();
    } on Object catch (e) {
      _warn('deleteAll', '*', e);
    }
  }
}
