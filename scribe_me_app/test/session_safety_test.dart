import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/config/app_config.dart';
import 'package:scribe_me_app/core/network/api_endpoints.dart';
import 'package:scribe_me_app/core/network/dio_client.dart';
import 'package:scribe_me_app/core/storage/secure_storage_service.dart';

class _Store extends SecureStorageService {
  @override
  Future<String?> get accessToken async => 'session';
  @override
  Future<String?> get refreshToken async => null;
  @override
  Future<String?> get csrfToken async => 'csrf';
  @override
  Future<void> saveCsrfToken(String value) async {}
  @override
  Future<void> clearSession() async {
    sessionVersion++;
  }
}

class _Status implements HttpClientAdapter {
  _Status(this.code);
  final int code;
  int calls = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return ResponseBody.fromString('{}', code);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'backend requires HTTPS without embedded credentials or query parameters',
    () {
      expect(AppConfig.validBackend(''), isFalse);
      expect(AppConfig.validBackend('http://example.invalid/'), isFalse);
      expect(AppConfig.validBackend('https://example.invalid/?key=1'), isFalse);
      expect(AppConfig.validBackend('https://example.invalid/api/'), isTrue);
    },
  );

  for (final code in [401, 403, 422, 500]) {
    test(
      'HTTP $code is not a success and only a terminal 401 expires a session',
      () async {
        final store = _Store();
        final client = DioClient(
          store,
          baseUrl: 'https://example.invalid/api/',
        );
        final adapter = _Status(code);
        client.dio.httpClientAdapter = adapter;
        var expired = 0;
        client.onSessionExpired = () => expired++;
        await expectLater(
          client.dio.get<dynamic>(ApiEndpoints.profile),
          throwsA(isA<DioException>()),
        );
        expect(adapter.calls, 1);
        expect(expired, code == 401 ? 1 : 0);
        expect(store.sessionVersion, expired);
        client.dio.close();
      },
    );
  }

  test('invalid login is not treated as an expired live session', () async {
    final store = _Store();
    final client = DioClient(store, baseUrl: 'https://example.invalid/api/');
    client.dio.httpClientAdapter = _Status(401);
    await expectLater(
      client.dio.post<dynamic>(ApiEndpoints.login),
      throwsA(isA<DioException>()),
    );
    expect(store.sessionVersion, 0);
    client.dio.close();
  });
}
