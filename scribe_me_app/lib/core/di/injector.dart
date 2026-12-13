import 'package:get_it/get_it.dart';

import '../models/system_models.dart';
import '../voice/live_assist_bridge.dart';
import '../voice/ai_voice_action_executor.dart';
import '../voice/ai_action_router.dart';
import '../storage/prefs_service.dart';
import '../config/app_config.dart';
import '../cubit/dev_mode_cubit.dart';
import '../cubit/ui_cubits.dart';
import '../network/api_client.dart';
import '../network/baseer_accounts.dart';
import '../network/backend_api.dart';
import '../network/dio_client.dart';
import '../services/analytics_service.dart';
import '../services/azure_tts_player.dart';
import '../services/egyptian_speech_config.dart';
import '../services/chime_service.dart';
import '../services/document_extraction_service.dart';
import '../services/pdf_raster_service.dart';
import '../services/speech_service.dart';
import '../services/permission_service.dart';
import '../services/private_gateway.dart';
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

/// Composition root. Register only the selected backend.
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
    getIt.registerLazySingleton<AnalyticsService>(AnalyticsService.new);
    getIt.registerLazySingleton<PermissionService>(PermissionService.new);
    final gateway = PrivateGateway.configured ? PrivateGateway() : null;
    if (gateway != null) getIt.registerSingleton<PrivateGateway>(gateway);
    getIt.registerLazySingleton<AzureTtsPlayer>(() => AzureTtsPlayer(
      gateway: gateway,
      enabled: prefs.cloudSpeech,
      allowDeviceFallback: prefs.allowDeviceFallback,
      config: EgyptianSpeechConfig(
        voice: EgyptianVoice.fromPref(prefs.egyptianVoice),
        pace: SpeechPace.fromPref(prefs.egyptianPace),
        prosody: ProsodyLevel.fromPref(prefs.egyptianProsody),
      ),
    ), dispose: (player) => player.dispose());
    getIt.registerLazySingleton<TtsService>(() => TtsService(neural: getIt<AzureTtsPlayer>()));
    getIt.registerLazySingleton<FrameGrabber>(FrameGrabber.new);
    getIt.registerLazySingleton<VisionService>(() => VisionService(gateway: gateway));
    getIt.registerLazySingleton<ChimeService>(ChimeService.new);
    getIt.registerLazySingleton<SpeechService>(SpeechService.new);
    getIt.registerLazySingleton<VibrationService>(VibrationService.new);
    getIt.registerLazySingleton<VoiceUiService>(() => VoiceUiService(tts: getIt<TtsService>()));
    getIt.registerLazySingleton<LiveAssistBridge>(LiveAssistBridge.new);
    getIt.registerLazySingleton<AiActionRouter>(
      () => AiActionRouter(vision: getIt<VisionService>()),
    );
    getIt.registerLazySingleton<AiVoiceActionExecutor>(
      () => AiVoiceActionExecutor(voice: getIt<VoiceUiService>()),
    );
    getIt.registerLazySingleton<GlobalVoiceController>(
      () => GlobalVoiceController(
        stt: getIt<SpeechService>(),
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

    final device = DeviceContext(deviceId: await secure.deviceId ?? '');
    if (AppConfig.demo) {
      getIt.registerLazySingleton<BackendApi>(() => MockBackend(hive, prefs));
    } else if (AppConfig.accounts) {
      final accounts = BaseerAccounts(secure, gateway!, device);
      getIt.registerSingleton<BaseerAccounts>(accounts);
      getIt.registerSingleton<BackendApi>(accounts);
    } else {
      getIt.registerLazySingleton<DioClient>(() => DioClient(secure, baseUrl: AppConfig.apiUrl));
      getIt.registerLazySingleton<BackendApi>(() => ApiClient(getIt<DioClient>(), deviceContext: device));
    }
    getIt.registerLazySingleton<BackendResolver>(() => BackendResolver(getIt<BackendApi>()));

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
    if (getIt.isRegistered<BaseerAccounts>()) getIt<BaseerAccounts>().onExpired = onExpired;
    if (getIt.isRegistered<DioClient>()) getIt<DioClient>().onSessionExpired = onExpired;
  }

  static Future<void> reset() => getIt.reset();
}
