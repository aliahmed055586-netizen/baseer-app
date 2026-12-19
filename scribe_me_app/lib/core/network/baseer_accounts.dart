import 'dart:convert';
import 'package:dio/dio.dart';
import '../error/failures.dart';
import '../models/system_models.dart';
import '../models/user_model.dart';
import '../services/private_gateway.dart';
import '../storage/secure_storage_service.dart';
import 'api_client.dart';
import 'dio_client.dart';

/// Legacy document/people routes have no remote destination in this build.
/// Only the Supabase client below can send the account credentials.
class BaseerAccounts extends ApiClient {
  BaseerAccounts(this.store, this.gateway, DeviceContext device, {Dio? client})
    : _http = client ?? Dio(),
      super(DioClient(store, baseUrl: ''), deviceContext: device) {
    gateway.tokenProvider = access;
  }
  final SecureStorageService store;
  final PrivateGateway gateway;
  final Dio _http;
  void Function()? onExpired;
  Future<String>? _refresh;
  static const origin = 'https://wemtxyhftgdcpdnikxkg.supabase.co';
  static const _key = 'sb_publishable_IUOAFFUVQdq3mIWA3o2HqA_1fKqPTD0';
  @override
  String get label => 'Baseer';

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, dynamic> body, {
    String method = 'POST',
    String? token,
  }) async {
    try {
      final response = await _http
          .request<dynamic>(
            '$origin/$path',
            data: body,
            options: Options(
              method: method,
              followRedirects: false,
              headers: {
                'apikey': _key,
                if (token != null) 'Authorization': 'Bearer $token',
              },
            ),
          )
          .timeout(const Duration(seconds: 15));
      return response.data is Map<String, dynamic>
          ? response.data as Map<String, dynamic>
          : {};
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final data = e.response?.data;
      if (status == 429)
        throw const ServerFailure('طلبات كتير. حاول بعد شوية.');
      if (status == null) throw const NetworkFailure();
      if (status >= 500) throw const ServerFailure('الخدمة غير متاحة مؤقتًا.');
      if (data is Map && data['code'] == 'email_not_confirmed')
        throw const AuthFailure('أكّد بريدك الإلكتروني الأول.');
      if (path.startsWith('rest/') && status != 401 && status != 403)
        throw const ServerFailure('تعذّر تحديث الحساب.');
      throw const AuthFailure('اتأكد من بيانات الحساب أو تأكيد البريد.');
    }
  }

  Future<Map<String, dynamic>> _account(String jwt) =>
      _request('rest/v1/rpc/baseer_account', {}, token: jwt);
  Future<AuthSession> _authenticate(
    String path,
    Map<String, dynamic> body,
  ) async {
    final data = await _request('auth/v1/$path', body);
    if (path == 'signup' && data['access_token'] == null)
      throw const AuthFailure(
        'راجع بريدك لتأكيد الحساب، وبعدها سجّل الدخول.',
        'confirmation',
      );
    final token = data['access_token'] as String;
    final user = UserModel.fromJson(await _account(token));
    if (user.id.isEmpty || data['user']?['id'] != user.id)
      throw const AuthFailure();
    return AuthSession(
      accessToken: token,
      refreshToken: data['refresh_token'] as String,
      user: user,
    );
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) => _authenticate('token?grant_type=password', {
    'email': email.trim(),
    'password': password,
  });
  @override
  Future<AuthSession> register({
    required String email,
    required String password,
    required String username,
  }) => _authenticate('signup', {
    'email': email.trim(),
    'password': password,
    'data': {'username': username.trim()},
  });
  @override
  Future<void> forgotPassword({required String email}) async {
    await _request('auth/v1/recover', {'email': email.trim()});
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = await fetchProfile();
    final verified = await login(email: user.email, password: currentPassword);
    try {
      if (verified.user.id != user.id) throw const AuthFailure();
      await _request(
        'auth/v1/user',
        {'password': newPassword},
        method: 'PUT',
        token: verified.accessToken,
      );
    } finally {
      await _revoke(verified.accessToken);
    }
  }

  Future<void> _revoke(String jwt) async {
    try {
      await _request('auth/v1/logout?scope=local', {}, token: jwt);
    } on Object {
      /* Always clear local state, even offline. */
    }
  }

  @override
  Future<void> logout() async {
    gateway.disconnect();
    final pending = _refresh;
    if (pending != null) {
      try {
        await pending;
      } on Object {}
    }
    final jwt = await store.accessToken;
    if (jwt != null) await _revoke(jwt);
    gateway.disconnect();
  }

  // exp is a refresh hint only; PostgREST validates the signature and owner.
  static bool needsRefresh(String token, DateTime now) {
    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))),
      );
      return (payload['exp'] as int) * 1000 <=
          now.millisecondsSinceEpoch + 60000;
    } on Object {
      return true;
    }
  }

  Future<String> access() async {
    final version = store.sessionVersion;
    final jwt = await store.accessToken;
    if (jwt == null || version != store.sessionVersion)
      throw const AuthFailure();
    if (!needsRefresh(jwt, DateTime.now())) return jwt;
    return _refresh ??= _rotate(version).whenComplete(() {
      _refresh = null;
    });
  }

  Future<void> _expire(int version) async {
    if (version != store.sessionVersion) return;
    gateway.disconnect();
    await store.clearSession();
    onExpired?.call();
  }

  Future<String> _rotate(int version) async {
    try {
      final refresh = await store.refreshToken;
      if (refresh == null) throw const AuthFailure();
      final data = await _request('auth/v1/token?grant_type=refresh_token', {
        'refresh_token': refresh,
      });
      final jwt = data['access_token'] as String;
      final owner = await store.userId;
      if (owner == null ||
          owner != data['user']?['id'] ||
          version != store.sessionVersion)
        throw const AuthFailure();
      await store.saveTokens(
        accessToken: jwt,
        refreshToken: data['refresh_token'] as String,
      );
      if (await store.accessToken != jwt ||
          await store.refreshToken != data['refresh_token']) {
        throw const AuthFailure();
      }
      return jwt;
    } on AuthFailure {
      await _expire(version);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> usage() async {
    final version = store.sessionVersion;
    try {
      final token = await access();
      final result = await _account(token);
      final id = await store.userId;
      if (id == null || result['id'] != id || version != store.sessionVersion)
        throw const AuthFailure();
      if (!gateway.connected) await gateway.connect(token);
      if (version != store.sessionVersion) throw const AuthFailure();
      return result;
    } on AuthFailure {
      await _expire(version);
      rethrow;
    }
  }

  @override
  Future<UserModel> fetchProfile() async => UserModel.fromJson(await usage());
  @override
  Future<UserModel> updateProfile(Map<String, dynamic> patch) async {
    final id = await store.userId;
    if (id == null) throw const AuthFailure();
    if (patch.isNotEmpty)
      await _request(
        'rest/v1/profiles?id=eq.${Uri.encodeComponent(id)}',
        patch,
        method: 'PATCH',
        token: await access(),
      );
    return fetchProfile();
  }
}
