import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../error/failures.dart';
import '../models/document_models.dart';
import '../models/media_models.dart';
import '../models/plan_model.dart';
import '../models/system_models.dart';
import '../models/user_model.dart';
import '../services/app_logger.dart';
import 'api_endpoints.dart';
import 'backend_api.dart';
import 'dio_client.dart';

/// Production implementation of [BackendApi] over Dio.
class ApiClient implements BackendApi {
  ApiClient(this._client, {required this.deviceContext});

  final DioClient _client;

  @override
  final DeviceContext deviceContext;

  @override
  String get label => 'remote:${_client.baseUrl}';

  Dio get _dio => _client.dio;

  // ------------------------------------------------------------------- auth
  @override
  Future<AuthSession> login({required String email, required String password}) async {
    final data = await _post(ApiEndpoints.login, {
      'email': email,
      'password': password,
      ...deviceContext.toJson(),
    });
    return AuthSession.fromJson(data);
  }

  @override
  Future<AuthSession> register({
    required String email,
    required String password,
    required String username,
  }) async {
    final data = await _post(ApiEndpoints.register, {
      'email': email,
      'password': password,
      'username': username,
      'auth_provider': 'email',
      ...deviceContext.toJson(),
    });
    return AuthSession.fromJson(data);
  }

  @override
  Future<AuthSession> signInWithGoogle({required String idToken, String? email}) async {
    final data = await _post(ApiEndpoints.googleToken, {
      'id_token': idToken,
      if (email != null) 'email': email,
      ...deviceContext.toJson(),
    });
    return AuthSession.fromJson(data);
  }

  @override
  Future<void> logout() async {
    try {
      await _post(ApiEndpoints.logout, {});
    } on Failure {
      // logout is best-effort; local state is cleared regardless
    }
  }

  @override
  Future<void> forgotPassword({required String email}) async {
    await _post(ApiEndpoints.forgotPassword, {'email': email});
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _post(ApiEndpoints.changePassword, {
      'current_password': currentPassword,
      'new_password': newPassword,
    });
  }

  // ---------------------------------------------------------------- profile
  @override
  Future<UserModel> fetchProfile() async {
    final data = await _get(ApiEndpoints.profile);
    return UserModel.fromJson(data);
  }

  @override
  Future<UserModel> updateProfile(Map<String, dynamic> patch) async {
    final data = await _pending('PATCH', ApiEndpoints.profile, patch);
    return UserModel.fromJson(data);
  }

  @override
  Future<UserModel> updatePersonality({
    String? aiName,
    String? personality,
    String? preferredName,
    String? voiceId,
    String? responseSpeed,
    String? language,
    String? descriptionLanguage,
  }) =>
      updateProfile({
        if (aiName != null) 'ai_name': aiName,
        if (personality != null) 'ai_personality': personality,
        if (preferredName != null) 'preferred_name': preferredName,
        if (voiceId != null) 'voice_id': voiceId,
        if (responseSpeed != null) 'response_speed': responseSpeed,
        if (language != null) 'language': language,
        if (descriptionLanguage != null) 'description_language': descriptionLanguage,
      });

  // ----------------------------------------------------------------- people
  @override
  Future<List<PersonModel>> fetchKnownPersons() async {
    final data = await _getList(ApiEndpoints.knownPersons);
    return data.map(PersonModel.fromJson).toList();
  }

  @override
  Future<PersonModel> addKnownPerson({required String name, required String imagePath}) async {
    final form = FormData.fromMap({
      'name': name,
      'image': await MultipartFile.fromFile(imagePath),
    });
    final res = await _dio.post<Map<String, dynamic>>(ApiEndpoints.knownPersons, data: form);
    return PersonModel.fromJson(_unwrap(res.data));
  }

  @override
  Future<void> deletePerson(String id) => deletePeople([id]);

  @override
  Future<void> deletePeople(List<String> ids) async {
    await _dio.request<dynamic>(
      ApiEndpoints.knownPersons,
      options: Options(method: 'DELETE', headers: {'Content-Type': 'application/json'}),
      data: {'ids': ids},
    );
  }

  // -------------------------------------------------------------- documents
  @override
  Future<ScannedFile> uploadDocument({
    required String filePath,
    required ScannedFileType type,
    void Function(double progress)? onProgress,
  }) async {
    final endpoint = type == ScannedFileType.pdf
        ? ApiEndpoints.extractTextFromPdf
        : ApiEndpoints.uploadPowerpoint;
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(filePath),
      ...deviceContext.toJson(),
    });
    final res = await _dio.post<Map<String, dynamic>>(
      endpoint,
      data: form,
      onSendProgress: (sent, total) {
        if (total > 0) onProgress?.call((sent / total).clamp(0, 1).toDouble());
      },
    );
    return ScannedFile.fromJson(_unwrap(res.data));
  }

  @override
  Future<ScannedFile> fetchDocument(String id) async {
    final data = await _get('${ApiEndpoints.history}$id/');
    return ScannedFile.fromJson(data);
  }

  @override
  Future<List<ScannedFile>> fetchHistory() async {
    final data = await _getList(ApiEndpoints.historyUser);
    return data.map(ScannedFile.fromJson).toList();
  }

  @override
  Future<void> deleteDocuments(List<String> ids) async {
    await _dio.request<dynamic>(
      ApiEndpoints.history,
      options: Options(method: 'DELETE', headers: {'Content-Type': 'application/json'}),
      data: {'ids': ids},
    );
  }

  @override
  Future<String> exportDocx(ScannedFile file) async {
    final data = await _post('${ApiEndpoints.history}${file.id}/docx/', {});
    return (data['download_url'] ?? '') as String;
  }

  // ------------------------------------------------------------------- chat
  @override
  Future<String> initializeChat({required String documentId, String? documentText}) async {
    final data = await _post(ApiEndpoints.initializeChat, {
      'document_id': documentId,
      if (documentText != null) 'document_text': documentText,
    });
    return (data['chat_id'] ?? data['session_id'] ?? documentId).toString();
  }

  @override
  Stream<String> streamChat({required String chatId, required String prompt}) async* {
    final response = await _dio.post<ResponseBody>(
      ApiEndpoints.chatStream,
      data: {'chat_id': chatId, 'message': prompt, 'stream': true},
      options: Options(responseType: ResponseType.stream),
    );
    final body = response.data;
    if (body == null) return;
    final lines = body.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.startsWith('data:')) {
        final payload = line.substring(5).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;
        try {
          final json = jsonDecode(payload) as Map<String, dynamic>;
          final chunk = (json['delta'] ?? json['content'] ?? json['text'] ?? '') as String;
          if (chunk.isNotEmpty) yield chunk;
        } on FormatException {
          yield payload;
        }
      }
    }
  }

  // ------------------------------------------------------------------ media
  @override
  Future<List<String>> fetchSnapPrompts() async {
    final data = await _get(ApiEndpoints.snapPrompts);
    return ((data['prompts'] as List?) ?? const []).cast<String>();
  }

  @override
  Future<MediaDescription> describeMedia({
    required List<String> paths,
    required MediaKind kind,
    String? languageCode,
  }) async {
    final form = FormData.fromMap({
      'media_type': kind.name,
      'language': languageCode ?? 'en',
      ...deviceContext.toJson(),
    });
    form.files.addAll([
      for (var i = 0; i < paths.length; i++)
        MapEntry('files[$i]', await MultipartFile.fromFile(paths[i])),
    ]);
    final res = await _dio.post<Map<String, dynamic>>(ApiEndpoints.describeMedia, data: form);
    return MediaDescription.fromJson(_unwrap(res.data));
  }

  @override
  Future<MediaDescription> describeVideoLink({required String url, String? languageCode}) async {
    final data = await _post(ApiEndpoints.video, {
      'video_link': url,
      'media_type': 'link',
      'language': languageCode ?? 'en',
    });
    return MediaDescription.fromJson(data);
  }

  @override
  Stream<String> askAboutMedia({required String mediaId, required String question}) async* {
    final response = await _dio.post<ResponseBody>(
      ApiEndpoints.askAboutImage,
      data: {'media_id': mediaId, 'question': question, 'stream': true},
      options: Options(responseType: ResponseType.stream),
    );
    final body = response.data;
    if (body == null) return;
    final lines = body.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      try {
        final json = jsonDecode(payload) as Map<String, dynamic>;
        final chunk = (json['delta'] ?? json['content'] ?? '') as String;
        if (chunk.isNotEmpty) yield chunk;
      } on FormatException {
        yield payload;
      }
    }
  }

  @override
  Future<MediaDescription> fetchMediaDescription(String id) async {
    final data = await _get('${ApiEndpoints.describeMedia}$id/');
    return MediaDescription.fromJson(data);
  }

  // ------------------------------------------------------------ live assist
  @override
  Future<List<VoiceModel>> fetchVoices() async {
    final data = await _get(ApiEndpoints.assistantVoices);
    return ((data['voices'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => VoiceModel.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<String> fetchOnboardingSpeech(String voiceId) async {
    final data = await _post(ApiEndpoints.assistantOnboardingSpeech, {'voice_id': voiceId});
    return (data['audio_url'] ?? '') as String;
  }

  @override
  Future<LiveKitCredentials> fetchLiveKitToken({
    required String sessionId,
    required bool screenShare,
  }) async {
    final data = await _post(ApiEndpoints.livekitToken, {
      'session_id': sessionId,
      'screen_share': screenShare,
      ...deviceContext.toJson(),
    });
    return LiveKitCredentials.fromJson(data);
  }

  @override
  Future<List<RecordingModel>> fetchRecordings() async {
    final data = await _getList(ApiEndpoints.liveAssistRecordings);
    return data.map(RecordingModel.fromJson).toList();
  }

  @override
  Future<RecordingModel> startRecording({required String sessionId}) async {
    final data = await _post(ApiEndpoints.liveAssistRecordings, {'session_id': sessionId});
    return RecordingModel.fromJson(data);
  }

  @override
  Future<RecordingModel> endRecording(String recordingId) async {
    final data = await _pending('PATCH', '${ApiEndpoints.liveAssistRecordings}$recordingId/', {
      'status': 'completed',
    });
    return RecordingModel.fromJson(data);
  }

  @override
  Future<String> fetchRecordingDownloadUrl(String recordingId) async {
    final data = await _get('${ApiEndpoints.liveAssistRecordings}$recordingId/');
    return (data['download_url'] ?? '') as String;
  }

  // -------------------------------------------------------------------- ops
  @override
  Future<VersionInfo> checkVersion(String currentVersion) async {
    final data = await _post(ApiEndpoints.checkVersion, {
      'version_name': currentVersion,
      ...deviceContext.toJson(),
    });
    return VersionInfo.fromJson(data);
  }

  @override
  Future<void> registerPushToken(String token) async {
    await _post(ApiEndpoints.onesignalRegister, {'push_token': token});
  }

  @override
  Future<void> unregisterPushToken(String token) async {
    await _post(ApiEndpoints.onesignalUnregister, {'push_token': token});
  }

  @override
  Future<List<PlanModel>> fetchPlans() async {
    final data = await _get('subscription/plans/');
    final list = (data['plans'] as List?) ?? const [];
    if (list.isEmpty) return PlanModel.catalogue;
    return list.whereType<Map>().map((e) => PlanModel.fromJson(e.cast<String, dynamic>())).toList();
  }

  // -------------------------------------------------------------- internals
  Future<Map<String, dynamic>> _get(String path, [Map<String, dynamic>? query]) async {
    final res = await _dio.get<dynamic>(path, queryParameters: query);
    return _unwrap(res.data);
  }

  Future<List<Map<String, dynamic>>> _getList(String path) async {
    final res = await _dio.get<dynamic>(path);
    final raw = res.data;
    if (raw is List) {
      return raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    final map = _unwrap(raw);
    final list = (map['results'] ?? map['data'] ?? map['items']) as List?;
    return (list ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final res = await _dio.post<dynamic>(path, data: body);
    return _unwrap(res.data);
  }

  Future<Map<String, dynamic>> _pending(
    String method,
    String path,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.request<dynamic>(path, data: body, options: Options(method: method));
    return _unwrap(res.data);
  }

  Map<String, dynamic> _unwrap(dynamic raw) {
    if (raw == null) return <String, dynamic>{};
    if (raw is Map) {
      final map = raw.cast<String, dynamic>();
      final inner = map['data'];
      if (inner is Map && (map['success'] == true || map.containsKey('status'))) {
        return inner.cast<String, dynamic>();
      }
      return map;
    }
    AppLogger.instance.log('api', 'unexpected payload type: ${raw.runtimeType}');
    throw const ServerFailure('Malformed server response', statusCode: 500);
  }
}
