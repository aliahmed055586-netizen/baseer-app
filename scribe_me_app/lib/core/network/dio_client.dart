import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../error/failures.dart';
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
        baseUrl: baseUrl,
        connectTimeout: AppConfig.connectTimeout,
        receiveTimeout: AppConfig.receiveTimeout,
        headers: {
          'Accept': 'application/json',
          'X-API-KEY': AppConfig.apiKey,
        },
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: _onRequest,
        onResponse: _onResponse,
        onError: _onError,
      ),
    );
    if (AppConfig.enableVerboseNetworkLogs && kDebugMode) {
      dio.interceptors.add(
        LogInterceptor(requestBody: false, responseBody: false, logPrint: _log),
      );
    }
  }

  final SecureStorageService _secure;
  final String _baseUrl;
  late final Dio dio;

  /// Set by the auth layer; invoked when refresh finally fails.
  SessionExpiredCallback? onSessionExpired;

  Completer<String?>? _refreshInFlight;

  String get baseUrl => _baseUrl;

  static void _log(Object? line) => debugPrint('[http] $line');

  Future<void> _onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final token = await _secure.accessToken;
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    // CSRF pair, mirroring the studied backend contract.
    final csrf = await _secure.csrfToken ?? _generateCsrf();
    await _secure.saveCsrfToken(csrf);
    options.headers['X-CSRF-TOKEN'] = csrf;
    options.headers['X-XSRF-TOKEN'] = csrf;
    handler.next(options);
  }

  void _onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    final status = response.statusCode ?? 0;
    if (status == 401) {
      // Handled through the error path so refresh/retry logic is centralised.
      handler.reject(
        DioException(
          requestOptions: response.requestOptions,
          response: response,
          type: DioExceptionType.badResponse,
        ),
      );
      return;
    }
    handler.next(response);
  }

  Future<void> _onError(DioException err, ErrorInterceptorHandler handler) async {
    final status = err.response?.statusCode;
    final isAuthPath = err.requestOptions.path.contains('users/auth/');

    if (status == 401 && !isAuthPath) {
      final refreshed = await _refreshTokenOnce();
      if (refreshed) {
        try {
          final clone = await dio.fetch<dynamic>(err.requestOptions);
          return handler.resolve(clone);
        } catch (_) {
          // fall through to session expiry below
        }
      }
      onSessionExpired?.call();
      return handler.reject(err);
    }
    handler.next(err);
  }

  /// Single-flight refresh: concurrent 401s share one refresh round-trip.
  Future<bool> _refreshTokenOnce() async {
    final pending = _refreshInFlight;
    if (pending != null) {
      final token = await pending.future;
      return token != null;
    }
    final completer = Completer<String?>();
    _refreshInFlight = completer;
    try {
      final refresh = await _secure.refreshToken;
      if (refresh == null || refresh.isEmpty) {
        completer.complete(null);
        return false;
      }
      final raw = Dio(
        BaseOptions(
          baseUrl: _baseUrl,
          connectTimeout: AppConfig.connectTimeout,
          headers: {'X-API-KEY': AppConfig.apiKey},
        ),
      );
      final res = await raw.post<Map<String, dynamic>>(
        'users/auth/refresh/',
        data: {'refresh_token': refresh},
      );
      final body = res.data ?? const <String, dynamic>{};
      final newAccess = (body['access_token'] ?? body['access']) as String?;
      if (newAccess == null || newAccess.isEmpty) {
        completer.complete(null);
        return false;
      }
      await _secure.saveTokens(
        accessToken: newAccess,
        refreshToken: (body['refresh_token'] ?? body['refresh']) as String? ?? refresh,
      );
      completer.complete(newAccess);
      return true;
    } on Object catch (e) {
      debugPrint('[http] refresh failed: $e');
      completer.complete(null);
      return false;
    } finally {
      _refreshInFlight = null;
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
      throw mapExceptionToFailure(e.type == DioExceptionType.receiveTimeout
          ? TimeoutException('receive timeout')
          : (e.error ?? e));
    }
  }
}
