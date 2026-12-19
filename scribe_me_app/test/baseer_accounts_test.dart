import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/error/failures.dart';
import 'package:scribe_me_app/core/models/system_models.dart';
import 'package:scribe_me_app/core/network/baseer_accounts.dart';
import 'package:scribe_me_app/core/services/private_gateway.dart';
import 'package:scribe_me_app/core/storage/secure_storage_service.dart';

class _Store extends SecureStorageService {
  String? access = 'expired';
  String? refresh = 'original';
  @override
  Future<String?> get userId async => 'owner';
  @override
  Future<String?> get accessToken async => access;
  @override
  Future<String?> get refreshToken async => refresh;
  @override
  Future<void> saveTokens({
    required String accessToken,
    String? refreshToken,
  }) async {
    access = accessToken;
    refresh = refreshToken;
  }

  @override
  Future<void> clearSession() async {
    sessionVersion++;
    access = null;
    refresh = null;
  }
}

void main() {
  late _Store store;
  late BaseerAccounts api;
  late List<RequestOptions> calls;
  late Map<String, dynamic> Function(RequestOptions) answer;
  setUp(() {
    store = _Store();
    calls = [];
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            calls.add(request);
            handler.resolve(
              Response<dynamic>(
                requestOptions: request,
                statusCode: 200,
                data: answer(request),
              ),
            );
          },
        ),
      );
    api = BaseerAccounts(
      store,
      PrivateGateway(),
      const DeviceContext(deviceId: 'test'),
      client: dio,
    );
  });
  test('registration without tokens requires confirmation', () async {
    answer = (_) => {'id': 'pending'};
    await expectLater(
      api.register(
        email: 'me@example.invalid',
        password: 'testing',
        username: 'me',
      ),
      throwsA(isA<AuthFailure>().having((e) => e.code, 'code', 'confirmation')),
    );
    expect(calls.single.uri.path, '/auth/v1/signup');
  });
  test(
    'Password login loads the verified profile with the session token',
    () async {
      answer = (r) => r.uri.path.endsWith('token')
          ? {
              'user': {'id': 'owner'},
              'access_token': 'jwt',
              'refresh_token': 'refresh',
            }
          : {'id': 'owner', 'email': 'verified@example.invalid'};
      final session = await api.login(
        email: 'verified@example.invalid',
        password: 'testing',
      );
      expect(calls.first.uri.queryParameters['grant_type'], 'password');
      expect(calls.first.data, {'email': 'verified@example.invalid', 'password': 'testing'});
      expect(calls.last.headers['Authorization'], 'Bearer jwt');
      expect(session.user.email, 'verified@example.invalid');
    },
  );
  test('parallel services share one rotation', () async {
    final payload = base64Url.encode(utf8.encode('{"exp":4102444800}'));
    final jwt = 'a.$payload.z';
    answer = (_) => {
      'user': {'id': 'owner'},
      'access_token': jwt,
      'refresh_token': 'new',
    };
    expect(await Future.wait([api.access(), api.access()]), [jwt, jwt]);
    expect(calls.single.uri.queryParameters['grant_type'], 'refresh_token');
    expect(store.refresh, 'new');
  });
  test('wrong owner during refresh invalidates local session', () async {
    answer = (_) => {
      'user': {'id': 'different'},
      'access_token': 'bad',
      'refresh_token': 'bad',
    };
    await expectLater(api.access(), throwsA(isA<AuthFailure>()));
    expect(store.access, isNull);
    expect(store.refresh, isNull);
  });
}
