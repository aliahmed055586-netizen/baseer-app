import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../config/app_config.dart';

/// Service availability comes from the authenticated gateway, never from a user-entered key.
class PrivateGateway extends ChangeNotifier {
  int _attempt = 0;
  static const root = 'https://baseer-api.vercel.app/api';
  static const configured = AppConfig.accounts;
  Future<String> Function()? tokenProvider;
  Set<String> _services = {};
  bool get connected => _services.isNotEmpty;
  bool supports(String name) => _services.contains(name);
  Future<Map<String, String>> headers() async {
    final attempt = _attempt;
    if (!connected) throw StateError('Disconnected');
    final jwt = await tokenProvider!();
    if (attempt != _attempt) throw StateError('Session changed');
    return {'Authorization': 'Bearer $jwt'};
  }

  void disconnect() {
    ++_attempt;
    _services = {};
    notifyListeners();
  }

  Future<bool> reconnect() async {
    final provider = tokenProvider;
    if (provider == null) return false;
    final attempt = _attempt;
    try {
      final token = await provider();
      if (attempt != _attempt) return connected;
      return await connect(token);
    } on Object {
      return false;
    }
  }

  Future<bool> connect(String token) async {
    if (!configured || token.length < 32) return false;
    final attempt = ++_attempt;
    final dio = Dio();
    try {
      final response = await dio
          .get<Map<String, dynamic>>(
            '$root/status',
            options: Options(
              followRedirects: false,
              headers: {'Authorization': 'Bearer $token'},
            ),
          )
          .timeout(const Duration(seconds: 8));
      final services = {
        'gemini',
        'nvidia',
        'tts',
      }.where((s) => response.data?[s] == true).toSet();
      if (attempt != _attempt || services.isEmpty) return false;
      _services = services;
      notifyListeners();
      return true;
    } on Object {
      return false;
    } finally {
      dio.close(force: true);
    }
  }
}
