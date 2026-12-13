import '../models/document_models.dart';
import '../models/media_models.dart';
import '../models/plan_model.dart';
import '../models/system_models.dart';
import '../models/user_model.dart';

/// The complete backend contract (see API_AND_DATA.md).
///
/// Two implementations exist and are swapped at runtime from the Dev Console:
///   * `ApiClient`     — real HTTP/Multiplexed calls through Dio (prod/dev)
///   * `MockBackend`   — deterministic local simulation (default), so every
///                       screen and flow works with no server and no network
abstract class BackendApi {
  /// Human-readable label for the Dev Console / diagnostics.
  String get label;

  // ------------------------------------------------------------------- auth
  Future<AuthSession> login({required String email, required String password});
  Future<AuthSession> register({
    required String email,
    required String password,
    required String username,
  });
  Future<AuthSession> signInWithGoogle({required String idToken, String? email});
  Future<void> logout();
  Future<void> forgotPassword({required String email});
  Future<void> changePassword({required String currentPassword, required String newPassword});

  // ---------------------------------------------------------------- profile
  Future<UserModel> fetchProfile();
  Future<UserModel> updateProfile(Map<String, dynamic> patch);
  Future<UserModel> updatePersonality({
    String? aiName,
    String? personality,
    String? preferredName,
    String? voiceId,
    String? responseSpeed,
    String? language,
    String? descriptionLanguage,
  });

  // ----------------------------------------------------------------- people
  Future<List<PersonModel>> fetchKnownPersons();
  Future<PersonModel> addKnownPerson({required String name, required String imagePath});
  Future<void> deletePerson(String id);
  Future<void> deletePeople(List<String> ids);

  // -------------------------------------------------------------- documents
  Future<ScannedFile> uploadDocument({
    required String filePath,
    required ScannedFileType type,
    void Function(double progress)? onProgress,
  });
  Future<ScannedFile> fetchDocument(String id);
  Future<List<ScannedFile>> fetchHistory();
  Future<void> deleteDocuments(List<String> ids);
  Future<String> exportDocx(ScannedFile file);

  // ------------------------------------------------------------------- chat
  Future<String> initializeChat({required String documentId, String? documentText});
  Stream<String> streamChat({required String chatId, required String prompt});

  // ------------------------------------------------------------------ media
  Future<List<String>> fetchSnapPrompts();
  Future<MediaDescription> describeMedia({
    required List<String> paths,
    required MediaKind kind,
    String? languageCode,
  });
  Future<MediaDescription> describeVideoLink({required String url, String? languageCode});
  Stream<String> askAboutMedia({required String mediaId, required String question});
  Future<MediaDescription> fetchMediaDescription(String id);

  // ------------------------------------------------------------ live assist
  Future<List<VoiceModel>> fetchVoices();
  Future<String> fetchOnboardingSpeech(String voiceId);
  Future<LiveKitCredentials> fetchLiveKitToken({required String sessionId, required bool screenShare});
  Future<List<RecordingModel>> fetchRecordings();
  Future<RecordingModel> startRecording({required String sessionId});
  Future<RecordingModel> endRecording(String recordingId);
  Future<String> fetchRecordingDownloadUrl(String recordingId);

  // -------------------------------------------------------------------- ops
  Future<VersionInfo> checkVersion(String currentVersion);
  Future<void> registerPushToken(String token);
  Future<void> unregisterPushToken(String token);

  /// Presentation catalogue (store products in prod; static table in mock).
  Future<List<PlanModel>> fetchPlans();

  /// Simulated device context (model/os/app version) attached to uploads.
  DeviceContext get deviceContext;
}
