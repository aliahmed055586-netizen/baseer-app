import 'dart:convert';
import 'package:dartz/dartz.dart';

import '../../core/di/backend_resolver.dart';
import '../../core/network/baseer_accounts.dart';
import '../../core/error/failures.dart';
import '../../core/models/user_model.dart';
import '../../core/services/app_logger.dart';
import '../../core/storage/secure_storage_service.dart';

/// Authentication: talks to the active backend and owns token persistence.
class AuthRepository {
  AuthRepository(this._resolver, this._secure);

  final BackendResolver _resolver;
  final SecureStorageService _secure;

  Future<Either<Failure, AuthSession>> login({
    required String email,
    required String password,
    bool remember = false,
  }) async {
    try {
      final session = await _resolver.current.login(
        email: email,
        password: password,
      );
      await _persist(session, remember: remember);
      return Right(session);
    } on Object catch (e) {
      AppLogger.instance.error('auth', e);
      return Left(_asFailure(e));
    }
  }

  Future<Either<Failure, AuthSession>> register({
    required String email,
    required String password,
    required String username,
  }) async {
    try {
      final session = await _resolver.current.register(
        email: email,
        password: password,
        username: username,
      );
      await _persist(session);
      return Right(session);
    } on Object catch (e) {
      AppLogger.instance.error('auth', e);
      return Left(_asFailure(e));
    }
  }

  Future<Either<Failure, Unit>> forgotPassword({required String email}) async {
    try {
      await _resolver.current.forgotPassword(email: email);
      return const Right(unit);
    } on Object catch (e) {
      return Left(_asFailure(e));
    }
  }

  Future<Either<Failure, Unit>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    try {
      await _resolver.current.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      return const Right(unit);
    } on Object catch (e) {
      return Left(_asFailure(e));
    }
  }

  Future<Either<Failure, Unit>> logout() async {
    try {
      await _resolver.current.logout();
    } on Object catch (e) {
      AppLogger.instance.log('auth', 'remote logout failed: $e');
    }
    await _secure.clearSession();
    return const Right(unit);
  }

  /// Restores the last cached user without a network round-trip (fast startup).
  Future<UserModel?> cachedUser() async {
    if (_resolver.current is BaseerAccounts) return null;
    final raw = await _secure.cachedProfile;
    if (raw == null || raw.isEmpty) return null;
    try {
      return UserModel.fromJson(_decode(raw));
    } on Object catch (_) {
      return null;
    }
  }

  Future<bool> hasSession() async {
    if (_resolver.current is BaseerAccounts && !await _secure.rememberMe) {
      await _secure.clearSession();
      return false;
    }
    final token = await _secure.accessToken;
    return token != null && token.isNotEmpty;
  }

  Future<void> cacheUser(UserModel user) async {
    await _secure.saveCachedProfile(_encode(user));
    await _secure.saveUserId(user.id);
  }

  Future<void> _persist(AuthSession session, {bool remember = true}) async {
    if (session.accessToken.trim().isEmpty || session.user.id.isEmpty) {
      throw const AuthFailure('استجابة تسجيل الدخول غير مكتملة.');
    }
    await _secure.clearSession();
    await _secure.saveTokens(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken,
    );
    await cacheUser(session.user);
    await _secure.saveCredentials(
      email: remember ? session.user.email : '',
      remember: remember,
    );
    final accounts = _resolver.current;
    if (accounts is BaseerAccounts) {
      if (await _secure.userId != session.user.id ||
          await _secure.refreshToken != session.refreshToken ||
          await _secure.accessToken != session.accessToken) {
        await _secure.clearSession();
        throw const CacheFailure();
      }
      await accounts.gateway.connect(session.accessToken);
    }
  }

  Failure _asFailure(Object e) => e is Failure ? e : mapExceptionToFailure(e);

  String _encode(UserModel user) => jsonEncode(user.toJson());
  Map<String, dynamic> _decode(String raw) =>
      jsonDecode(raw) as Map<String, dynamic>;
}
