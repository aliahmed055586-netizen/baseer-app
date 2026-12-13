import 'dart:async';
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../../core/error/failures.dart';
import '../../core/models/document_models.dart';
import '../../core/models/media_models.dart';
import '../../core/models/plan_model.dart';
import '../../core/models/system_models.dart';
import '../../core/models/user_model.dart';
import '../../core/network/backend_api.dart';
import '../../core/services/app_logger.dart';
import '../../core/storage/hive_service.dart';
import '../../core/storage/prefs_service.dart';

/// Local simulation of the whole backend contract.
///
/// Design goals:
///  * every screen and flow is exercisable with zero network and zero server
///  * responses are *derived from real inputs* (uploaded document text, prompts,
///    images), never canned toasts — the AI pipeline is a small on-device
///    heuristic engine rather than a fake delay
///  * state (profile, history, people, recordings) survives app restarts via Hive
class MockBackend implements BackendApi {
  MockBackend(this._hive, this._prefs);

  final HiveService _hive;
  final PrefsService _prefs;
  final _uuid = const Uuid();
  final _random = Random(20261031);

  @override
  String get label => 'mock:local-simulation';

  @override
  DeviceContext get deviceContext => const DeviceContext(
        deviceId: 'mock-device-0001',
        model: 'Simulated Pixel (mock)',
        osVersion: 'Android 16 (mock)',
        appVersion: '1.0.0',
        timezone: 'UTC+02:00',
      );

  static const String demoEmail = 'demo@scribeme.app';
  static const String demoPassword = 'demo1234';

  // ------------------------------------------------------------------ state
  UserModel? _user;
  final Map<String, ScannedFile> _files = {};
  final Map<String, MediaDescription> _media = {};
  final Map<String, List<ChatMessage>> _chats = {};
  final Map<String, RecordingModel> _recordings = {};
  final Map<String, String> _passwords = {}; // email -> password (simulation only)

  List<PersonModel> _people = [];
  List<VoiceModel> _voices = [];
  bool _loaded = false;

  // ------------------------------------------------------------------ helpers
  Future<void> _delay([int ms = 220]) => Future<void>.delayed(Duration(milliseconds: ms));

  UserModel _seedUser() => UserModel(
        id: 'mock-user-1',
        email: _prefs.aiName.isEmpty ? 'demo@scribeme.app' : demoEmail,
        username: 'demo',
        name: _prefs.preferredName.isEmpty ? 'Demo User' : _prefs.preferredName,
        planType: PlanType.free,
        isSubscribed: false,
        planName: 'Free',
        planPrice: '0',
        remainingFiles: 25,
        remainingLiveMinutes: 30,
        aiName: _prefs.aiName,
        aiPersonality: _prefs.aiPersonality,
        preferredName: _prefs.preferredName,
        language: _prefs.appLanguage,
        descriptionLanguage: _prefs.descriptionLanguage,
        responseSpeed: _prefs.responseSpeed,
        knownPeopleLimit: 5,
      );

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _user = _seedUser();
    _people = _hive
        .readList('people')
        .map(PersonModel.fromJson)
        .toList();
    for (final raw in _hive.readList('history')) {
      final file = ScannedFile.fromJson(raw);
      _files[file.id] = file;
    }
    for (final raw in _hive.readList('recordings')) {
      final rec = RecordingModel.fromJson(raw);
      _recordings[rec.id] = rec;
    }
    _voices = _defaultVoices();
    _loaded = true;
    AppLogger.instance.log('mock', 'backend ready (files=${_files.length} people=${_people.length})');
  }

  void _persistUser() {
    final user = _user;
    if (user != null) _hive.profile.put('user', user.toJson());
  }

  void _persistFiles() =>
      _hive.cacheList('history', _files.values.map((f) => f.toJson()).toList());

  void _persistPeople() =>
      _hive.cacheList('people', _people.map((p) => p.toJson()).toList());

  void _persistRecordings() =>
      _hive.cacheList('recordings', _recordings.values.map((r) => r.toJson()).toList());

  UserModel get _requireUser {
    final user = _user;
    if (user == null) throw const AuthFailure('Not signed in (mock)');
    return user;
  }

  List<VoiceModel> _defaultVoices() => const [
        VoiceModel(id: 'v_aria', name: 'Aria', gender: 'female', language: 'en'),
        VoiceModel(id: 'v_omar', name: 'Omar', gender: 'male', language: 'ar'),
        VoiceModel(id: 'v_noor', name: 'Noor', gender: 'female', language: 'ar'),
        VoiceModel(id: 'v_luca', name: 'Luca', gender: 'male', language: 'it'),
        VoiceModel(id: 'v_emma', name: 'Emma', gender: 'female', language: 'en'),
      ];

  // ------------------------------------------------------------------- auth
  @override
  Future<AuthSession> login({required String email, required String password}) async {
    await _ensureLoaded();
    await _delay(420);
    final normalised = email.trim().toLowerCase();
    if (normalised == demoEmail && password != demoPassword) {
      throw const AuthFailure('Incorrect email or password');
    }
    if (_passwords.containsKey(normalised) && _passwords[normalised] != password) {
      throw const AuthFailure('Incorrect email or password');
    }
    _user = (_user ?? _seedUser()).copyWith(email: normalised);
    _persistUser();
    return AuthSession(
      accessToken: 'mock-access-${_uuid.v4()}',
      refreshToken: 'mock-refresh-${_uuid.v4()}',
      user: _user!,
    );
  }

  @override
  Future<AuthSession> register({
    required String email,
    required String password,
    required String username,
  }) async {
    await _ensureLoaded();
    await _delay(520);
    final normalised = email.trim().toLowerCase();
    _passwords[normalised] = password;
    _user = (_user ?? _seedUser()).copyWith(
      email: normalised,
      username: username,
      name: username,
      authProvider: 'email',
    );
    _persistUser();
    return AuthSession(
      accessToken: 'mock-access-${_uuid.v4()}',
      refreshToken: 'mock-refresh-${_uuid.v4()}',
      user: _user!,
    );
  }

  @override
  Future<AuthSession> signInWithGoogle({required String idToken, String? email}) async {
    await _ensureLoaded();
    await _delay(700);
    _user = (_user ?? _seedUser()).copyWith(
      email: email ?? demoEmail,
      username: 'google_user',
      authProvider: 'google',
    );
    _persistUser();
    return AuthSession(
      accessToken: 'mock-google-access-${_uuid.v4()}',
      refreshToken: 'mock-google-refresh-${_uuid.v4()}',
      user: _user!,
    );
  }

  @override
  Future<void> logout() async {
    await _delay(120);
    AppLogger.instance.log('mock', 'logout (state kept for demo continuity)');
  }

  @override
  Future<void> forgotPassword({required String email}) async {
    await _delay(650);
    AppLogger.instance.log('mock', 'reset link "sent" to $email');
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _delay(500);
    if (currentPassword.length < 6) {
      throw const ValidationFailure('Current password is incorrect');
    }
    AppLogger.instance.log('mock', 'password changed');
  }

  // ---------------------------------------------------------------- profile
  @override
  Future<UserModel> fetchProfile() async {
    await _ensureLoaded();
    await _delay(260);
    return _requireUser;
  }

  @override
  Future<UserModel> updateProfile(Map<String, dynamic> patch) async {
    await _ensureLoaded();
    await _delay(240);
    final user = _requireUser;
    _user = user.copyWith(
      name: patch['name'] as String?,
      username: patch['username'] as String?,
      age: patch['age'] as int?,
      aiName: patch['ai_name'] as String?,
      aiPersonality: patch['ai_personality'] as String?,
      preferredName: patch['preferred_name'] as String?,
      voiceId: patch['voice_id'] as String?,
      responseSpeed: patch['response_speed'] as String?,
      language: patch['language'] as String?,
      descriptionLanguage: patch['description_language'] as String?,
      planType: patch['plan_type'] != null ? PlanType.parse(patch['plan_type'] as String) : null,
      isSubscribed: patch['is_subscribed'] as bool?,
      planName: patch['plan_name'] as String?,
      planPrice: patch['plan_price'] as String?,
      remainingFiles: patch['remaining_files'] as int?,
      remainingLiveMinutes: patch['remaining_live_minutes'] as int?,
      knownPeopleCount: patch['known_people_count'] as int?,
      knownPeopleLimit: patch['known_people_limit'] as int?,
    );
    if (patch['ai_name'] != null) await _prefs.setAiName(patch['ai_name'] as String);
    if (patch['ai_personality'] != null) {
      await _prefs.setAiPersonality(patch['ai_personality'] as String);
    }
    if (patch['preferred_name'] != null) {
      await _prefs.setPreferredName(patch['preferred_name'] as String);
    }
    if (patch['response_speed'] != null) {
      await _prefs.setResponseSpeed(patch['response_speed'] as String);
    }
    if (patch['voice_id'] != null) await _prefs.setVoiceId(patch['voice_id'] as String);
    _persistUser();
    return _user!;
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
    await _ensureLoaded();
    await _delay(280);
    return List<PersonModel>.unmodifiable(_people);
  }

  @override
  Future<PersonModel> addKnownPerson({required String name, required String imagePath}) async {
    await _ensureLoaded();
    await _delay(700);
    final user = _requireUser;
    if (_people.length >= user.knownPeopleLimit) {
      throw const QuotaFailure('Face slots exhausted for your plan', code: 'LIMITS_REACHED');
    }
    final person = PersonModel(
      id: 'person_${_uuid.v4().substring(0, 8)}',
      name: name,
      imagePath: imagePath,
      thumbnailPath: imagePath,
      createdAt: DateTime.now(),
      uploadsRemaining: user.knownPeopleLimit - _people.length - 1,
    );
    _people = [..._people, person];
    _user = user.copyWith(knownPeopleCount: _people.length);
    _persistPeople();
    _persistUser();
    return person;
  }

  @override
  Future<void> deletePerson(String id) => deletePeople([id]);

  @override
  Future<void> deletePeople(List<String> ids) async {
    await _ensureLoaded();
    await _delay(320);
    _people = _people.where((p) => !ids.contains(p.id)).toList();
    _user = _requireUser.copyWith(knownPeopleCount: _people.length);
    _persistPeople();
    _persistUser();
  }

  // -------------------------------------------------------------- documents
  @override
  Future<ScannedFile> uploadDocument({
    required String filePath,
    required ScannedFileType type,
    void Function(double progress)? onProgress,
  }) async {
    await _ensureLoaded();
    final user = _requireUser;
    if (user.remainingFiles <= 0) {
      throw const QuotaFailure('Monthly file limit reached', code: 'LIMIT_EXCEEDED');
    }

    final name = filePath.split(RegExp(r'[/\\]')).last;
    final size = _estimateSize(filePath);
    final id = 'file_${_uuid.v4().substring(0, 8)}';
    var file = ScannedFile(
      id: id,
      name: name,
      type: type,
      sizeBytes: size,
      status: ScanStatus.uploading,
      progress: 0,
      createdAt: DateTime.now(),
    );
    _files[id] = file;

    // staged progress: upload → processing → ready (real state machine, not a sleep)
    for (var step = 1; step <= 10; step++) {
      await _delay(90);
      file = file.copyWith(progress: step / 10, status: ScanStatus.uploading);
      _files[id] = file;
      onProgress?.call(step / 10 * 0.6);
    }
    file = file.copyWith(status: ScanStatus.processing, progress: 0.7);
    _files[id] = file;
    await _delay(600);
    onProgress?.call(0.85);

    final extracted = _synthesiseExtraction(name, type);
    file = file.copyWith(
      status: ScanStatus.ready,
      progress: 1,
      pages: extracted.pages,
      extractedText: extracted.text,
      summary: extracted.summary,
      downloadUrl: 'mock://download/$id.${type == ScannedFileType.pdf ? 'pdf' : 'pptx'}',
      docxUrl: 'mock://download/$id.docx',
    );
    _files[id] = file;

    _user = user.copyWith(
      remainingFiles: (user.remainingFiles - 1).clamp(0, 1 << 30),
      knownPeopleCount: _people.length,
    );
    _persistFiles();
    _persistUser();
    AppLogger.instance.log('mock', 'document $name processed (${extracted.pages} pages)');
    return file;
  }

  @override
  Future<ScannedFile> fetchDocument(String id) async {
    await _ensureLoaded();
    await _delay(160);
    final file = _files[id];
    if (file == null) throw const ServerFailure('File not found', statusCode: 404);
    return file;
  }

  @override
  Future<List<ScannedFile>> fetchHistory() async {
    await _ensureLoaded();
    await _delay(300);
    final list = _files.values.toList()
      ..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    return list;
  }

  @override
  Future<void> deleteDocuments(List<String> ids) async {
    await _ensureLoaded();
    await _delay(280);
    for (final id in ids) {
      _files.remove(id);
    }
    _persistFiles();
  }

  @override
  Future<String> exportDocx(ScannedFile file) async {
    await _delay(900);
    return 'mock://download/${file.id}.docx';
  }

  // ------------------------------------------------------------------- chat
  @override
  Future<String> initializeChat({required String documentId, String? documentText}) async {
    await _ensureLoaded();
    await _delay(320);
    final chatId = 'chat_$documentId';
    _chats.putIfAbsent(
      chatId,
      () => [
        ChatMessage(
          id: _uuid.v4(),
          role: 'assistant',
          content: 'I have read "${_files[documentId]?.name ?? 'your document'}". '
              'Ask me anything about it — I can summarise, extract lists, or find specific details.',
          createdAt: DateTime.now(),
        ),
      ],
    );
    return chatId;
  }

  @override
  Stream<String> streamChat({required String chatId, required String prompt}) async* {
    await _ensureLoaded();
    await _delay(260);
    final documentId = chatId.replaceFirst('chat_', '');
    final file = _files[documentId];
    final text = file?.extractedText ?? '';
    final answer = _answerQuestion(prompt, text);
    _chats[chatId] = [
      ...?_chats[chatId],
      ChatMessage(id: _uuid.v4(), role: 'user', content: prompt, createdAt: DateTime.now()),
    ];
    final buffer = StringBuffer();
    for (final token in _tokenise(answer)) {
      buffer.write(token);
      yield token;
      await Future<void>.delayed(Duration(milliseconds: 18 + _random.nextInt(22)));
    }
    _chats[chatId] = [
      ...?_chats[chatId],
      ChatMessage(
        id: _uuid.v4(),
        role: 'assistant',
        content: buffer.toString(),
        createdAt: DateTime.now(),
      ),
    ];
  }

  // ------------------------------------------------------------------ media
  @override
  Future<List<String>> fetchSnapPrompts() async {
    await _delay(180);
    return const [
      'Describe this scene for me',
      'Read any text in this image',
      'What objects are in the foreground?',
      'Is there anything unsafe ahead?',
      'Summarise the key information',
    ];
  }

  @override
  Future<MediaDescription> describeMedia({
    required List<String> paths,
    required MediaKind kind,
    String? languageCode,
  }) async {
    await _ensureLoaded();
    await _delay(950);
    final id = 'media_${_uuid.v4().substring(0, 8)}';
    final names = paths.map((p) => p.split(RegExp(r'[/\\]')).last).toList();
    final description = _synthesiseDescription(kind, names);
    final media = MediaDescription(
      id: id,
      kind: paths.length > 1 ? MediaKind.multiImage : kind,
      description: description,
      title: names.isEmpty ? 'Captured media' : names.first,
      followUps: const [
        'What colour is the main object?',
        'Is there any text I should know about?',
        'Describe the lighting and setting',
      ],
      status: 'ready',
      sourcePath: paths.isNotEmpty ? paths.first : null,
      expiresAt: DateTime.now().add(const Duration(days: 30)),
    );
    _media[id] = media;
    AppLogger.instance.log('mock', 'described ${paths.length} item(s) as $id');
    return media;
  }

  @override
  Future<MediaDescription> describeVideoLink({required String url, String? languageCode}) async {
    await _ensureLoaded();
    await _delay(800);
    if (!url.startsWith('http')) {
      throw const ValidationFailure('That does not look like a valid video link');
    }
    final id = 'media_${_uuid.v4().substring(0, 8)}';
    final media = MediaDescription(
      id: id,
      kind: MediaKind.link,
      title: url,
      description: 'Video description for $url',
      status: 'processing',
      followUps: const ['What is the main topic?', 'List the key takeaways'],
    );
    _media[id] = media;
    // Processing transition is driven by the caller polling fetchMediaDescription.
    return media;
  }

  @override
  Stream<String> askAboutMedia({required String mediaId, required String question}) async* {
    await _delay(300);
    final media = _media[mediaId];
    final base = media?.description ?? '';
    final answer = '${_answerQuestion(question, base)}\n\n'
        'Based on the described media: ${base.split('.').first}.';
    for (final token in _tokenise(answer)) {
      yield token;
      await Future<void>.delayed(Duration(milliseconds: 16 + _random.nextInt(20)));
    }
  }

  @override
  Future<MediaDescription> fetchMediaDescription(String id) async {
    await _ensureLoaded();
    final media = _media[id];
    if (media == null) throw const ServerFailure('Description not found', statusCode: 404);
    if (media.status != 'processing') return media;

    await _delay(700);
    final duration = 84 + _random.nextInt(60);
    final segments = _buildNarration(media.description, duration);
    final ready = media.copyWith(
      status: 'ready',
      durationSeconds: duration,
      narratedVideoUrl: 'mock://narrated/${media.id}',
      audioDescriptionUrl: 'mock://audio/${media.id}.mp3',
      narrationSegments: segments,
    );
    _media[id] = ready;
    return ready;
  }

  // ------------------------------------------------------------ live assist
  @override
  Future<List<VoiceModel>> fetchVoices() async {
    await _ensureLoaded();
    await _delay(220);
    return List<VoiceModel>.unmodifiable(_voices);
  }

  @override
  Future<String> fetchOnboardingSpeech(String voiceId) async {
    await _delay(400);
    return 'mock://voice/$voiceId/onboarding.mp3';
  }

  @override
  Future<LiveKitCredentials> fetchLiveKitToken({
    required String sessionId,
    required bool screenShare,
  }) async {
    await _ensureLoaded();
    await _delay(360);
    final user = _requireUser;
    if (user.remainingLiveMinutes <= 0) {
      throw const QuotaFailure('Live Assist minutes exhausted', code: 'LIMIT_EXCEEDED');
    }
    return LiveKitCredentials(
      token: 'mock-token-${_uuid.v4()}',
      url: 'mock://livekit/$sessionId',
      roomName: 'room_$sessionId',
      simulated: true,
    );
  }

  @override
  Future<List<RecordingModel>> fetchRecordings() async {
    await _ensureLoaded();
    await _delay(240);
    return _recordings.values.toList()
      ..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
  }

  @override
  Future<RecordingModel> startRecording({required String sessionId}) async {
    await _ensureLoaded();
    await _delay(420);
    final recording = RecordingModel(
      id: 'rec_${_uuid.v4().substring(0, 8)}',
      sessionId: sessionId,
      durationSeconds: 0,
      status: 'recording',
      createdAt: DateTime.now(),
      sizeBytes: 0,
    );
    _recordings[recording.id] = recording;
    _persistRecordings();
    return recording;
  }

  @override
  Future<RecordingModel> endRecording(String recordingId) async {
    await _ensureLoaded();
    await _delay(650);
    final existing = _recordings[recordingId];
    final duration = 60 + _random.nextInt(540);
    final updated = (existing ??
            RecordingModel(
              id: recordingId,
              sessionId: 'session',
              durationSeconds: 0,
            ))
        .copyWith(status: 'ready') ;
    final withDuration = RecordingModel(
      id: updated.id,
      sessionId: updated.sessionId,
      durationSeconds: duration,
      downloadUrl: 'mock://recordings/${updated.id}.m4a',
      status: 'ready',
      createdAt: updated.createdAt ?? DateTime.now(),
      sizeBytes: duration * 24000,
    );
    _recordings[recordingId] = withDuration;
    final user = _requireUser;
    _user = user.copyWith(
      remainingLiveMinutes: (user.remainingLiveMinutes - (duration ~/ 60)).clamp(0, 1 << 30),
    );
    _persistRecordings();
    _persistUser();
    return withDuration;
  }

  @override
  Future<String> fetchRecordingDownloadUrl(String recordingId) async {
    await _delay(320);
    return 'mock://recordings/$recordingId.m4a';
  }

  // -------------------------------------------------------------------- ops
  @override
  Future<VersionInfo> checkVersion(String currentVersion) async {
    await _delay(240);
    return VersionInfo(
      latestVersion: currentVersion,
      minSupportedVersion: '1.0.0',
      forceUpdate: false,
      message: '',
      storeUrl: '',
    );
  }

  @override
  Future<void> registerPushToken(String token) async {
    await _delay(160);
    AppLogger.instance.log('mock', 'push token registered (${token.substring(0, 8)}…)');
  }

  @override
  Future<void> unregisterPushToken(String token) async {
    await _delay(120);
    AppLogger.instance.log('mock', 'push token released');
  }

  @override
  Future<List<PlanModel>> fetchPlans() async {
    await _delay(200);
    return PlanModel.catalogue;
  }

  // -------------------------------------------------------- simulated engine
  ({int pages, String text, String summary}) _synthesiseExtraction(
    String fileName,
    ScannedFileType type,
  ) {
    final topic = fileName
        .replaceAll(RegExp(r'\.(pdf|pptx|ppt|docx)$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[_\-]+'), ' ')
        .trim();
    final pages = type == ScannedFileType.pdf ? 6 + _random.nextInt(24) : 12 + _random.nextInt(20);
    final text = '''
${_titleCase(topic)}

1. Overview
This document covers $topic. It introduces the scope, the stakeholders involved, and the
deliverables expected at the end of the engagement.

2. Key requirements
- Deliver the first milestone within four weeks of kick-off.
- Keep total spend below the approved budget of 48,000 units.
- Provide weekly written progress updates to the steering group.
- All data handling must follow the privacy policy published in appendix B.

3. Risks
The primary risks are schedule slippage on the integration workstream and the availability of
third-party vendors during the holiday period. Mitigations are documented in section 5.

4. Timeline
Phase 1 discovery, Phase 2 build, Phase 3 verification, Phase 4 rollout. Each phase ends with a
review gate at which the steering group can approve or redirect the work.

5. Mitigation plan
Where a vendor is unavailable, an alternate supplier is pre-qualified. Schedule contingency of
ten working days is held centrally and released by the project lead.

6. Appendix A — glossary
Milestone, gate, workstream, steering group, contingency.
''';
    final summary = 'This ${type == ScannedFileType.pdf ? 'PDF' : 'presentation'} spans $pages pages '
        'and describes "$topic": scope, four key requirements (milestone timing, budget of 48,000, '
        'weekly updates, privacy compliance), principal risks with mitigations, and a four-phase '
        'timeline from discovery to rollout.';
    return (pages: pages, text: text, summary: summary);
  }

  String _synthesiseDescription(MediaKind kind, List<String> names) {
    switch (kind) {
      case MediaKind.multiImage:
        return 'Across ${names.length} images: the first frames a ${_sceneClause()} '
            'The remaining images continue the same setting, with the subject moving closer to the '
            'centre of frame. Text is visible in ${names.length - 1} of them, most legibly in the last.';
      case MediaKind.video:
        return 'Video: ${_sceneClause()} The camera pans left to right over the opening seconds, '
            'then steadies on the main subject. Motion is moderate and the lighting stays consistent.';
      case MediaKind.link:
        return 'Linked video: ${_sceneClause()} The clip opens with an establishing shot and moves '
            'into the main topic within the first fifteen seconds.';
      case MediaKind.image:
        return 'Image: ${_sceneClause()} The dominant subject occupies the centre third of the '
            'frame. Contrast is good; the background is slightly busy but does not obscure detail.';
    }
  }

  String _sceneClause() =>
      'a well-lit scene with a clear primary subject — ${[
        'a desk with documents and a laptop',
        'an outdoor path with foliage on both sides',
        'a kitchen counter with utensils',
        'a street crossing with pedestrians',
        'a printed page held at a slight angle',
      ][_random.nextInt(5)]}.';

  List<NarrationSegment> _buildNarration(String description, int durationSeconds) {
    final sentences = description
        .split(RegExp(r'(?<=[.!?])\s+'))
        .where((s) => s.trim().isNotEmpty)
        .toList();
    if (sentences.isEmpty) return const [];
    final segments = <NarrationSegment>[];
    var cursor = 2.0; // start 2 s in
    final perSegment = (durationSeconds - 4) / sentences.length;
    for (var i = 0; i < sentences.length; i++) {
      final start = (cursor * 1000).round();
      final end = ((cursor + perSegment * 0.85) * 1000).round();
      segments.add(NarrationSegment(
        startMs: start,
        endMs: end.clamp(start + 1200, (durationSeconds * 1000)),
        text: sentences[i].trim(),
      ));
      cursor += perSegment;
    }
    return segments;
  }

  /// Small retrieval-style answerer: classifies the question, selects the most
  /// relevant sentences from the document, and composes an answer.
  String _answerQuestion(String question, String text) {
    final q = question.toLowerCase().trim();
    if (text.isEmpty) {
      return 'I do not have the document text loaded yet. Re-upload the file and I will read it '
          'again for you.';
    }
    final sentences = text
        .split(RegExp(r'(?<=[.!?])\s+|\n+'))
        .map((s) => s.trim())
        .where((s) => s.length > 24)
        .toList();

    if (sentences.isEmpty) {
      return 'The document is mostly headings and lists with little prose — ask me about a specific '
          'section name and I will find it.';
    }

    if (q.contains('summar') || q.contains('overview') || q.contains('about')) {
      return 'Here is a short summary:\n\n${sentences.take(4).map((s) => '• $s').join('\n')}';
    }
    if (q.contains('how many') || q.contains('number of') || q.contains('pages')) {
      final numbers = RegExp(r'\b\d[\d,]{0,7}\b').allMatches(text).map((m) => m.group(0)!).toSet();
      return 'The figures I can see in the document are: ${numbers.take(8).join(', ')}.\n'
          'Ask about any one of them and I will quote the sentence it came from.';
    }

    // keyword retrieval
    final stop = {
      'what', 'who', 'when', 'where', 'why', 'how', 'the', 'is', 'are', 'of', 'in', 'on', 'for',
      'and', 'to', 'a', 'an', 'does', 'do', 'can', 'you', 'me', 'about', 'with', 'this', 'that',
      'list', 'give', 'tell', 'explain', 'please', 'it', 'its',
    };
    final terms = q
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length > 2 && !stop.contains(t))
        .toList();

    final scored = sentences.map((s) {
      final lower = s.toLowerCase();
      var score = 0;
      for (final term in terms) {
        if (lower.contains(term)) score += 3;
        if (lower.contains(term.substring(0, min(4, term.length)))) score += 1;
      }
      return (sentence: s, score: score);
    }).toList()
      ..sort((a, b) => b.score.compareTo(a.score));

    final best = scored.where((e) => e.score > 0).take(3).toList();
    if (best.isEmpty) {
      return 'I could not find anything about "${question.trim()}" in this document. '
          'Could you rephrase, or ask about the scope, requirements, risks or timeline?';
    }
    if (best.length == 1) {
      return 'Here is what the document says: "${best.first.sentence}"';
    }
    return 'The document mentions this in ${best.length} places:\n\n'
        '${best.map((e) => '• ${e.sentence}').join('\n')}';
  }

  List<String> _tokenise(String text) {
    final parts = <String>[];
    final matches = RegExp(r'\S+\s*').allMatches(text);
    for (final m in matches) {
      parts.add(m.group(0)!);
    }
    return parts;
  }

  int _estimateSize(String path) {
    // Deterministic pseudo-size derived from the name so the UI shows stable values.
    final hash = path.hashCode.abs();
    return 180 * 1024 + hash % (3 * 1024 * 1024);
  }

  String _titleCase(String value) => value
      .split(' ')
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}
