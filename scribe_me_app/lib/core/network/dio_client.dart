import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../error/failures.dart';
import 'api_endpoints.dart';
import '../storage/secure_storage_service.dart';

/// Result of a token-refresh attempt, surfaced to the UI so it can push
/// `SessionRecoveryScreen` when the refresh ladder is exhausted.
enum RefreshOutcome { refreshed, notNeeded, failed }

typedef SessionExpiredCallback = void Function();

/// Production HTTP client:
///  * Bearer JWT in `Authorization`
///  * static app key in `X-API-KEY`
///  * CSRF headers (`X-CSRF-TOKEN` + `X-XSRF-TOKEN`) — Django-style backend
///  * single-flight 401 → refresh-token → retry, then session-expiry callback
class DioClient {
  DioClient(this._secure, {required String baseUrl}) : _baseUrl = baseUrl {
    dio = Dio(
      BaseOptions(
        baseUrl: AppConfig.validBackend(baseUrl) ? baseUrl : '',
        connectTimeout: AppConfig.connectTimeout,
        receiveTimeout: AppConfig.receiveTimeout,
        headers: {'Accept': 'application/json', 'X-API-KEY': AppConfig.apiKey},
        followRedirects: false,
      ),
    );
    dio.interceptors.add(
      InterceptorsWrapper(onRequest: _onRequest, onError: _onError),
    );
    if (AppConfig.enableVerboseNetworkLogs && kDebugMode) {
      dio.interceptors.add(
        LogInterceptor(
          requestHeader: false,
          responseHeader: false,
          logPrint: _log,
        ),
      );
    }
  }

  final SecureStorageService _secure;
  final String _baseUrl;
  late final Dio dio;

  /// Set by the auth layer; invoked when refresh finally fails.
  SessionExpiredCallback? onSessionExpired;

  String get baseUrl => _baseUrl;

  static void _log(Object? line) => debugPrint('[http] $line');

  Future<void> _onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (!AppConfig.validBackend(_baseUrl)) {
      return handler.reject(
        DioException(
          requestOptions: options,
          error: const ServerFailure('الخدمة دي محتاجة اتصال بخادم بصير.'),
        ),
      );
    }
    final version = _secure.sessionVersion;
    options.extra['sessionVersion'] ??= version;
    final token = await _secure.accessToken;
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    // CSRF pair, mirroring the studied backend contract.
    final csrf = await _secure.csrfToken ?? _generateCsrf();
    await _secure.saveCsrfToken(csrf);
    options.headers['X-CSRF-TOKEN'] = csrf;
    options.headers['X-XSRF-TOKEN'] = csrf;
    if (options.extra['sessionVersion'] != _secure.sessionVersion) {
      return handler.reject(
        DioException(requestOptions: options, error: const AuthFailure()),
      );
    }
    handler.next(options);
  }

  Future<void> _onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final request = err.requestOptions;
    final status = err.response?.statusCode;
    if (status != 401 ||
        request.path.startsWith('users/auth/') ||
        request.extra['sessionVersion'] != _secure.sessionVersion) {
      return handler.next(err);
    }
    final version = _secure.sessionVersion;
    if (request.extra['retried'] != true) {
      try {
        final current = await _secure.accessToken;
        if (version != _secure.sessionVersion) return handler.next(err);
        // A concurrent request may already have rotated the access token.
        final rotated =
            current != null &&
            request.headers['Authorization'] != 'Bearer $current';
        final refreshed =
            rotated ||
            await _refreshTokenOnce(version) == RefreshOutcome.refreshed;
        if (version != _secure.sessionVersion) return handler.next(err);
        if (refreshed) {
          request.extra['retried'] = true;
          final data = request.data;
          if (data is FormData) request.data = data.clone();
          return handler.resolve(await dio.fetch<dynamic>(request));
        }
      } on DioException catch (retryError) {
        // A timeout/5xx is not evidence of an expired account.
        return handler.reject(retryError);
      } on Object {
        return handler.reject(err);
      }
    }
    if (version == _secure.sessionVersion) {
      final clearing = _secure.clearSession();
      onSessionExpired?.call();
      await clearing;
    }
    handler.reject(err);
  }

  Future<RefreshOutcome>? _refresh;
  int? _refreshVersion;

  Future<RefreshOutcome> _refreshTokenOnce(int version) {
    if (_refreshVersion == version && _refresh != null) return _refresh!;
    _refreshVersion = version;
    return _refresh = _rotate(version).whenComplete(() {
      if (_refreshVersion == version) _refresh = null;
    });
  }

  Future<RefreshOutcome> _rotate(int version) async {
    final refresh = await _secure.refreshToken;
    if (refresh == null ||
        refresh.isEmpty ||
        version != _secure.sessionVersion) {
      return RefreshOutcome.failed;
    }
    final raw = Dio(
      BaseOptions(
        baseUrl: _baseUrl,
        connectTimeout: AppConfig.connectTimeout,
        receiveTimeout: AppConfig.receiveTimeout,
        followRedirects: false,
        headers: {'X-API-KEY': AppConfig.apiKey},
      ),
    );
    try {
      final res = await raw.post<Map<String, dynamic>>(
        'users/auth/refresh/',
        data: {'refresh_token': refresh},
      );
      final body = res.data ?? const <String, dynamic>{};
      final access = body['access_token'] ?? body['access'];
      if (access is! String ||
          access.isEmpty ||
          version != _secure.sessionVersion) {
        return RefreshOutcome.failed;
      }
      await _secure.saveTokens(
        accessToken: access,
        refreshToken:
            (body['refresh_token'] ?? body['refresh']) as String? ?? refresh,
      );
      return RefreshOutcome.refreshed;
    } on DioException catch (e) {
      if (const [400, 401, 403].contains(e.response?.statusCode))
        return RefreshOutcome.failed;
      rethrow;
    } finally {
      raw.close();
    }
  }

  String _generateCsrf() {
    final now = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final rand = identityHashCode(Object()).toRadixString(16);
    return '$now$rand'.padRight(32, '0').substring(0, 32);
  }

  /// Convenience wrapper translating transport errors into domain failures.
  Future<T> guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on DioException catch (e) {
      throw mapExceptionToFailure(
        e.type == DioExceptionType.receiveTimeout
            ? TimeoutException('receive timeout')
            : (e.error ?? e),
      );
    }
  }
}
