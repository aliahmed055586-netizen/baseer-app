import 'package:get_it/get_it.dart';
import '../voice/live_assist_bridge.dart';
import '../voice/ai_voice_action_executor.dart';
import '../voice/ai_action_router.dart';
import '../storage/prefs_service.dart';
import '../config/app_config.dart';
import '../cubit/dev_mode_cubit.dart';
import '../cubit/ui_cubits.dart';
import '../network/api_client.dart';
import '../network/backend_api.dart';
import '../network/dio_client.dart';
import '../services/analytics_service.dart';
import '../services/azure_tts_player.dart';
import '../services/chime_service.dart';
import '../services/document_extraction_service.dart';
import '../services/pdf_raster_service.dart';
import '../services/speech_service.dart';
import '../services/permission_service.dart';
import '../services/device_control_service.dart';
import '../services/platform_bridge.dart';
import '../services/tts_service.dart';
import '../services/vision_service.dart';
import '../services/frame_grabber.dart';
import '../storage/hive_service.dart';
import '../storage/secure_storage_service.dart';
import '../../feature/auth/presentation/cubit/session_cubit.dart';
import '../../data/mock/mock_backend.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/document_repository.dart';
import '../../data/repositories/live_assist_repository.dart';
import '../../data/repositories/media_repository.dart';
import '../../data/repositories/people_repository.dart';
import '../../data/repositories/profile_repository.dart';
import '../../data/repositories/system_repository.dart';
import 'backend_resolver.dart';
import '../services/vibration_service.dart';
import '../services/voice_ui_service.dart';
import '../voice/global_voice_controller.dart';

final GetIt getIt = GetIt.instance;

/// Composition root. Everything is a lazy singleton so the app boots fast and
/// the Dev Console can swap the active backend without rebuilding the graph.
class Injector {
  Injector._();

  static Future<void> init({
    required PrefsService prefs,
    required HiveService hive,
    required SecureStorageService secure,
  }) async {
    // ---- infrastructure
    getIt.registerSingleton<PrefsService>(prefs);
    getIt.registerSingleton<HiveService>(hive);
    getIt.registerSingleton<SecureStorageService>(secure);
    getIt.registerLazySingleton<PlatformBridge>(PlatformBridge.new);
    getIt.registerLazySingleton<DeviceControlService>(DeviceControlService.new);
    getIt.registerLazySingleton<AnalyticsService>(AnalyticsService.new);
    getIt.registerLazySingleton<PermissionService>(PermissionService.new);
    getIt.registerLazySingleton<TtsService>(TtsService.new);
    getIt.registerLazySingleton<AzureTtsPlayer>(
      () => AzureTtsPlayer(fallback: getIt<TtsService>()),
    );
    getIt.registerLazySingleton<FrameGrabber>(FrameGrabber.new);
    getIt.registerLazySingleton<VisionService>(VisionService.new);
    getIt.registerLazySingleton<ChimeService>(ChimeService.new);
    getIt.registerLazySingleton<SpeechService>(SpeechService.new);
    getIt.registerLazySingleton<VibrationService>(VibrationService.new);
    getIt.registerLazySingleton<VoiceUiService>(VoiceUiService.new);
    getIt.registerLazySingleton<LiveAssistBridge>(LiveAssistBridge.new);
    getIt.registerLazySingleton<AiActionRouter>(
      () => AiActionRouter(vision: getIt<VisionService>()),
    );
    getIt.registerLazySingleton<AiVoiceActionExecutor>(
      () => AiVoiceActionExecutor(voice: getIt<VoiceUiService>()),
    );
    getIt.registerLazySingleton<GlobalVoiceController>(
      () => GlobalVoiceController(
        voice: getIt<VoiceUiService>(),
        // The controller watches TTS so it never acts on the app's own voice.
        ttsSpeaking: getIt<TtsService>().speaking,
      ),
    );
    getIt.registerLazySingleton<PdfRasterService>(PdfRasterService.new);
    getIt.registerLazySingleton<DocumentExtractionService>(
      () => DocumentExtractionService(getIt<PdfRasterService>(), getIt<VisionService>()),
    );

    // ---- vision provider chosen in Settings, applied before the first frame
    final storedProvider = prefs.visionProvider;
    getIt<VisionService>().setPreference(
      VisionProviderPreference.values.firstWhere(
        (value) => value.name == storedProvider,
        orElse: () => VisionProviderPreference.auto,
      ),
    );
    getIt<VisionService>().setObjectConfidence(prefs.detectorConfidence);

    // ---- vibration alerts switch, honoured before the first hazard
    getIt<VibrationService>().alertsEnabled = prefs.vibrationAlerts;

    // ---- spoken UI + global voice navigation preferences
    getIt<VoiceUiService>().enabled = prefs.voiceUiGuidance;
    getIt<GlobalVoiceController>().enabled = prefs.globalVoice;

    // ---- global cubits
    getIt.registerLazySingleton<DevModeCubit>(() => DevModeCubit(getIt<PrefsService>()));
    getIt.registerLazySingleton<ThemeCubit>(() => ThemeCubit(getIt<PrefsService>()));
    getIt.registerLazySingleton<LocalizationCubit>(() => LocalizationCubit(getIt<PrefsService>()));
    getIt.registerLazySingleton<HapticCubit>(() => HapticCubit(getIt<PrefsService>()));
    getIt.registerLazySingleton<SoundProcessingCubit>(
      () => SoundProcessingCubit(getIt<PrefsService>()),
    );

    // ---- networking: one Dio client per environment + the local simulation
    getIt.registerLazySingleton<DioClient>(
      () => DioClient(getIt<SecureStorageService>(), baseUrl: AppConfig.prodBaseUrl),
      instanceName: 'prod',
    );
    getIt.registerLazySingleton<DioClient>(
      () => DioClient(getIt<SecureStorageService>(), baseUrl: AppConfig.devBaseUrl),
      instanceName: 'dev',
    );
    getIt.registerLazySingleton<BackendApi>(
      () => MockBackend(getIt<HiveService>(), getIt<PrefsService>()),
      instanceName: 'mock',
    );
    getIt.registerLazySingleton<BackendApi>(
      () => ApiClient(
        getIt<DioClient>(instanceName: 'prod'),
        deviceContext: MockBackend(getIt<HiveService>(), getIt<PrefsService>()).deviceContext,
      ),
      instanceName: 'prod',
    );
    getIt.registerLazySingleton<BackendApi>(
      () => ApiClient(
        getIt<DioClient>(instanceName: 'dev'),
        deviceContext: MockBackend(getIt<HiveService>(), getIt<PrefsService>()).deviceContext,
      ),
      instanceName: 'dev',
    );
    getIt.registerLazySingleton<BackendResolver>(
      () => BackendResolver(
        mock: getIt<BackendApi>(instanceName: 'mock'),
        dev: getIt<BackendApi>(instanceName: 'dev'),
        prod: getIt<BackendApi>(instanceName: 'prod'),
        devMode: getIt<DevModeCubit>(),
      ),
    );

    // ---- repositories
    getIt.registerLazySingleton<AuthRepository>(
      () => AuthRepository(getIt<BackendResolver>(), getIt<SecureStorageService>()),
    );
    getIt.registerLazySingleton<ProfileRepository>(
      () => ProfileRepository(getIt<BackendResolver>()),
    );
    getIt.registerLazySingleton<DocumentRepository>(
      () => DocumentRepository(getIt<BackendResolver>()),
    );
    getIt.registerLazySingleton<MediaRepository>(() => MediaRepository(getIt<BackendResolver>()));
    getIt.registerLazySingleton<PeopleRepository>(() => PeopleRepository(getIt<BackendResolver>()));
    getIt.registerLazySingleton<LiveAssistRepository>(
      () => LiveAssistRepository(getIt<BackendResolver>()),
    );
    getIt.registerLazySingleton<SystemRepository>(() => SystemRepository(getIt<BackendResolver>()));

    // ---- session (global auth state; created after repositories)
    getIt.registerLazySingleton<SessionCubit>(
      () => SessionCubit(getIt<AuthRepository>(), getIt<ProfileRepository>()),
    );
  }

  /// Wires the session-expiry hook of the production client to a callback.
  static void bindSessionExpiry(void Function() onExpired) {
    if (getIt.isRegistered<DioClient>(instanceName: 'prod')) {
      getIt<DioClient>(instanceName: 'prod').onSessionExpired = onExpired;
    }
    if (getIt.isRegistered<DioClient>(instanceName: 'dev')) {
      getIt<DioClient>(instanceName: 'dev').onSessionExpired = onExpired;
    }
  }

  static Future<void> reset() => getIt.reset();
}
