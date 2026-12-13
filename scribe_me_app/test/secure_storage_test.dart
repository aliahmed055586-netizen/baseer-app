import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/storage/secure_storage_service.dart';

/// A Keystore that always fails, like a device whose encrypted entries can no
/// longer be decrypted (app data restored from a backup, Keystore reset, or an
/// OS upgrade). Before the guards, the first read threw out of `main()` before
/// `runApp`, so the app never opened.
class _FailingKeystore extends FlutterSecureStorage {
  const _FailingKeystore();

  static final PlatformException _failure = PlatformException(
    code: 'Exception',
    message: 'javax.crypto.BadPaddingException: Unable to decrypt',
  );

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw _failure;

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw _failure;

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw _failure;

  @override
  Future<void> deleteAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw _failure;
}

void main() {
  group('SecureStorageService survives an unusable Keystore', () {
    final secure = SecureStorageService(const _FailingKeystore());

    test('reads degrade to null instead of throwing', () async {
      expect(await secure.deviceId, isNull);
      expect(await secure.accessToken, isNull);
      expect(await secure.refreshToken, isNull);
      expect(await secure.cachedEmail, isNull);
      expect(await secure.cachedPassword, isNull);
      expect(await secure.cachedProfile, isNull);
      expect(await secure.userId, isNull);
      expect(await secure.csrfToken, isNull);
      expect(await secure.sessionId, isNull);
    });

    test('boolean reads degrade to false', () async {
      expect(await secure.rememberMe, isFalse);
      expect(await secure.sessionActive, isFalse);
      expect(await secure.sessionPaused, isFalse);
    });

    test('writes and deletes are no-ops, not failures', () async {
      await expectLater(secure.saveDeviceId('dev-1'), completes);
      await expectLater(secure.saveTokens(accessToken: 'a', refreshToken: 'r'), completes);
      await expectLater(secure.saveUserId('u'), completes);
      await expectLater(secure.saveCsrfToken('c'), completes);
      await expectLater(secure.saveCachedProfile('{}'), completes);
      await expectLater(
        secure.saveCredentials(email: 'demo@scribeme.app', password: 'demo1234', remember: true),
        completes,
      );
      await expectLater(
        secure.saveSessionState(active: true, paused: false, sessionId: 's1'),
        completes,
      );
      await expectLater(secure.clearSession(), completes);
      await expectLater(secure.clearAll(), completes);
    });

    test('isAvailable reports the store is unusable', () async {
      expect(await secure.isAvailable, isFalse);
    });
  });
}
