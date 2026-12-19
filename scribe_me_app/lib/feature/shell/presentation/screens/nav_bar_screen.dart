import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/cubit/dev_mode_cubit.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/device_control_service.dart';
import '../../../../core/services/platform_bridge.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/services/vibration_service.dart';
import '../../../../core/services/vision_service.dart';
import '../../../../core/services/voice_ui_service.dart';
import '../../../../core/theme/baseer_graphics.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/voice/ai_action_router.dart';
import '../../../../core/voice/ai_voice_action_executor.dart';
import '../../../../core/voice/global_voice_controller.dart';
import '../../../../core/voice/live_assist_bridge.dart';
import '../../../../core/voice/screen_announcements.dart';
import '../../../../core/voice/voice_action.dart';
import '../../../../core/voice/voice_command.dart';
import '../../../../core/voice/voice_task.dart';
import '../../../dev_console/presentation/screens/dev_console_screen.dart';
import '../../../home/presentation/cubit/scan_cubit.dart';
import '../../../home/presentation/screens/file_history_screen.dart';
import '../../../home/presentation/screens/home_screen.dart';
import '../../../live_assist/presentation/screens/glasses_setup_screen.dart';
import '../../../live_assist/presentation/screens/live_assist_screen.dart';
import '../../../profile/presentation/screens/profile_screen.dart';
import '../../../profile/presentation/screens/settings_screen.dart';
import '../../../snap/presentation/screens/snap_screen.dart';
import '../../../../core/models/document_models.dart';

/// Shell for the four primary tabs. Owns the scan cubit so the share-intent
/// ingest path can push directly into the Smart Scan flow.
class NavBarScreen extends StatefulWidget {
  const NavBarScreen({super.key});

  static const String route = '/navBar';

  @override
  State<NavBarScreen> createState() => _NavBarScreenState();
}

class _NavBarScreenState extends State<NavBarScreen> {
  int _index = 0;
  StreamSubscription<String>? _shareSub;
  StreamSubscription<String>? _wakeSub;
  final _bridge = getIt<PlatformBridge>();
  final _deviceControl = getIt<DeviceControlService>();

  /// Multi-step phone tasks with the spoken send-confirmation gate. Built
  /// lazily because it captures the global voice controller (for confirm).
  late final VoiceTaskRunner _taskRunner = _buildTaskRunner();

  VoiceTaskRunner _buildTaskRunner() {
    return VoiceTaskRunner(
      voice: getIt<VoiceUiService>(),
      onOpenApp: (app) async => await _deviceControl.launchApp(app) != null,
      onClickElement: _deviceControl.clickByText,
      onTypeText: _deviceControl.typeIntoFocused,
      onDeviceGlobal: _deviceControl.globalAction,
      onDeviceSetting: _deviceControl.setSetting,
      confirm: (question) =>
          getIt<GlobalVoiceController>().confirmAction(question),
    );
  }

  /// Mirrors the global controller so the indicator stays honest.
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    _consumeShareIntents();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initVoiceNavigation());
  }

  /// Wires app-wide voice navigation: the controller asks this shell to switch
  /// tabs, the shell feeds it the live app state, and the AI action executor runs
  /// whatever the model decided the user wanted.
  Future<void> _initVoiceNavigation() async {
    final controller = getIt<GlobalVoiceController>();
    controller.onNavigateTab = (index) {
      if (!mounted) return;
      setState(() => _index = index);
      unawaited(controller.setScreen(index));
      if (mounted) setState(() => _listening = controller.listening);
    };
    controller.onDocumentCommand = _handleDocumentCommand;
    controller.contextProvider = _voiceContext;
    controller.router = getIt<AiActionRouter>();
    controller.executor = _buildActionExecutor();
    // The camera tab shares this recogniser, so its phrases come back here.
    //
    // Deliberately not gated on the current tab: "اشرح" must work from anywhere.
    // Live Assist decides what it can actually do with it (explain the running
    // camera, or say the camera is not on) instead of the shell guessing.
    final liveBridge = getIt<LiveAssistBridge>();
    controller.onLiveVoice = (transcript) async {
      final handler = liveBridge.onSpokenText;
      if (handler == null) {
        AppLogger.instance.log('voice', 'camera request but Live Assist is not wired');
        await getIt<VoiceUiService>().announce(
          'المساعد المباشر مش شغال دلوقتي. افتح شاشة الكاميرا وجرب تاني.',
        );
        return;
      }
      await handler(transcript);
    };
    controller.onLiveStop = () async => liveBridge.onStopSpoken?.call();
    controller.onDeviceTask = (task) async {
      await _taskRunner.run(task);
    };
    await controller.start();
    if (mounted) setState(() => _listening = controller.listening);
    await _initWakeEvents();
  }

  /// Wires the native voice-open events: "يا بصير" heard with the screen off
  /// (or the floating bubble tapped) must land in a *running* live
  /// description without the user touching anything. Also consumes a wake
  /// event that fired before Dart subscribed (cold start over the lock
  /// screen), and restarts the wake-word service when the user left it on.
  Future<void> _initWakeEvents() async {
    _wakeSub = _deviceControl.wakeEvents.listen(
      (event) {
        if (mounted) unawaited(_handleWakeEvent(event));
      },
      onError: (Object error) =>
          AppLogger.instance.log('wake', 'event stream error: $error'),
    );
    final pending = await _deviceControl.getPendingWakeEvent();
    if (pending != null && mounted) {
      await _handleWakeEvent(pending);
    }
    if (getIt<PrefsService>().wakeWordEnabled) {
      final started = await _deviceControl.startWakeWord();
      AppLogger.instance.log('wake', 'wake word service restarted at launch: $started');
    }
  }

  /// Brings Live Assist forward and starts its session (the cubit speaks its
  /// own greeting, so there is deliberately no extra announcement here when
  /// the session actually starts).
  Future<void> _handleWakeEvent(String event) async {
    AppLogger.instance.log('wake', 'event: $event');
    await _navigateToScreen('live');
    final startSession = getIt<LiveAssistBridge>().startSession;
    if (startSession != null) {
      await startSession();
      return;
    }
    await getIt<VoiceUiService>().announce(
      'أهلاً بيك في بصير. افتح المساعد المباشر وقولي ابدأ الوصف، وأنا معاك.',
      force: true,
    );
  }

  /// The live state sent with every AI request, so the model can resolve "ده" and
  /// "شغّله" instead of guessing.
  VoiceAppContext _voiceContext() {
    final scan = context.read<ScanCubit>().state;
    final bridge = getIt<LiveAssistBridge>();
    const tabNames = ['home', 'scan', 'live', 'profile'];
    final screen = _index >= 0 && _index < tabNames.length ? tabNames[_index] : 'unknown';
    return VoiceAppContext(
      screen: screen,
      hasDocument: scan.extractedText.trim().isNotEmpty,
      pageCount: scan.pageTexts.where((p) => p.trim().isNotEmpty).length,
      currentPage: scan.pageIndex + 1,
      walkingMode: bridge.walkingModeActive?.call() ?? false,
      visionProvider: getIt<VisionService>().preference.name,
    );
  }

  /// Wires every capability the executor can invoke. Each callback talks to the
  /// real cubit or service — nothing here is simulated.
  AiVoiceActionExecutor _buildActionExecutor() {
    final bridge = getIt<LiveAssistBridge>();
    final executor = getIt<AiVoiceActionExecutor>();
    executor
      ..onNavigateScreen = _navigateToScreen
      ..onWalkingMode = (enabled) async {
        final handler = bridge.walkingMode;
        if (handler == null) {
          await getIt<VoiceUiService>().announce('المساعد المباشر لسه مش جاهز، جرب تاني.');
          return;
        }
        await handler(enabled);
      }
      ..onSetProvider = (provider) async {
        final value = VisionProviderPreference.values.firstWhere(
          (p) => p.name == provider,
          orElse: () => VisionProviderPreference.auto,
        );
        getIt<VisionService>().setPreference(value);
        await getIt<PrefsService>().setVisionProvider(value.name);
      }
      ..onTestVibration = () async {
        await getIt<VibrationService>().testPulse();
      }
      ..onPick = ({required bool image}) async {
        if (!mounted) return;
        final scan = context.read<ScanCubit>();
        await scan.announcePick(image: image);
        if (image) {
          await scan.captureDocumentPage(fromCamera: false);
        } else {
          await scan.pickAndUpload(ScannedFileType.pdf);
        }
      }
      ..onDocumentControl = (control, page) async {
        if (!mounted) return;
        final scan = context.read<ScanCubit>();
        switch (control) {
          case 'read':
            await scan.readCurrentPageAloud();
          case 'summarize':
            await scan.summarizeDocument();
          case 'stop':
            await getIt<VoiceUiService>().stop();
          case 'nextPage':
            await scan.nextPage();
          case 'previousPage':
            await scan.previousPage();
          case 'goToPage':
            await scan.goToPage(page ?? 1);
          default:
            AppLogger.instance.log('voice', 'unknown document control "$control"');
        }
      }
      ..onSummarize = () async {
        if (!mounted) return;
        await context.read<ScanCubit>().summarizeDocument();
      }
      ..onAskVision = (question) async {
        final handler = bridge.askVision;
        if (handler == null) {
          await getIt<VoiceUiService>().announce('المساعد المباشر لسه مش جاهز، جرب تاني.');
          return;
        }
        await handler(question);
      }
      ..onAnswerQuestion = (question) async {
        if (!mounted) return;
        await context.read<ScanCubit>().answerAboutDocument(question);
      }
      // Phone control: every handler answers honestly (package opened / tapped /
      // typed / status word) and the executor turns that into spoken Egyptian
      // confirmation — including naming the exact switch to flip when the
      // accessibility service is off.
      ..onOpenApp = (app) async {
        final opened = await _deviceControl.launchApp(app);
        return opened == null ? null : app;
      }
      ..onClickElement = _deviceControl.clickByText
      ..onTypeText = _deviceControl.typeIntoFocused
      ..onDeviceGlobal = _deviceControl.globalAction
      ..onDeviceSetting = (setting, enabled) =>
          _deviceControl.setSetting(setting, enabled)
      ..onReadNotifications = () async {
        final items = await _deviceControl.getRecentNotifications();
        return items.take(5).map((n) => n.spokenLine).toList();
      }
      ..onReadScreen = () async {
        final nodes = await _deviceControl.getScreenNodes(limit: 40);
        final seen = <String>{};
        final lines = <String>[];
        for (final node in nodes) {
          if (!seen.add(node.label)) continue;
          lines.add(node.isButtonLike ? '${node.label} (زر)' : node.label);
          if (lines.length >= 12) break;
        }
        return lines;
      };
    executor.onRunTask = (task) => _taskRunner.run(task);
    return executor;
  }

  /// Switches to a tab by name, or pushes the route for screens that are not tabs.
  Future<void> _navigateToScreen(String screen) async {
    final tab = AiVoiceActionExecutor.screenTabs[screen];
    if (tab != null) {
      if (!mounted) return;
      setState(() => _index = tab);
      await getIt<GlobalVoiceController>().setScreen(tab);
      return;
    }
    if (!mounted) return;
    final route = switch (screen) {
      'settings' => SettingsScreen.route,
      'history' => FileHistoryScreen.route,
      'glasses' => GlassesSetupScreen.route,
      _ => null,
    };
    if (route == null) {
      AppLogger.instance.log('voice', 'no route for screen "$screen"');
      return;
    }
    await Navigator.of(context).pushNamed(route);
  }

  /// Hands-free document actions, spoken by the cubit itself where it has more
  /// context than the shell (which document is open, how many pages).
  Future<void> _handleDocumentCommand(VoiceCommand command) async {
    if (!mounted) return;
    final scan = context.read<ScanCubit>();
    switch (command.type) {
      case VoiceCommandType.pickDocument:
        await scan.announcePick(image: false);
        await scan.pickAndUpload(ScannedFileType.pdf);
      case VoiceCommandType.pickImage:
        await scan.announcePick(image: true);
        await scan.captureDocumentPage(fromCamera: false);
      case VoiceCommandType.read:
        // Includes the "nothing extracted yet" case: the cubit announces, extracts
        // and then reads, instead of answering "no text".
        await scan.readCurrentPageAloud();
      case VoiceCommandType.summarize:
        await scan.summarizeDocument();
      case VoiceCommandType.nextPage:
        await scan.nextPage();
      case VoiceCommandType.previousPage:
        await scan.previousPage();
      case VoiceCommandType.question:
        await scan.answerAboutDocument(command.transcript);
      default:
        AppLogger.instance.log('voice', 'unhandled document command ${command.type.name}');
    }
  }

  Future<void> _toggleListening() async {
    final controller = getIt<GlobalVoiceController>();
    await controller.toggle();
    if (mounted) setState(() => _listening = controller.listening);
  }

  /// Files shared into Baseer from other apps (ACTION_SEND) land here.
  Future<void> _consumeShareIntents() async {
    if (!(Platform.isAndroid || Platform.isIOS)) return;
    final cubit = context.read<ScanCubit>();
    try {
      final pdf = await _bridge.takeSharedPdf();
      if (pdf != null && pdf.isNotEmpty) {
        setState(() => _index = 0);
        await cubit.ingestExternalFile(pdf, isPdf: true);
        return;
      }
      final pptx = await _bridge.takeSharedPptx();
      if (pptx != null && pptx.isNotEmpty) {
        setState(() => _index = 0);
        await cubit.ingestExternalFile(pptx, isPdf: false);
        return;
      }
      final images = await _bridge.takeSharedImages();
      if (images.isNotEmpty) {
        setState(() => _index = 1);
      }
    } on Object catch (_) {
      // share ingest is opportunistic; a failure must never block startup
    }
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    _wakeSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final announcement = ScreenAnnouncements.forTab(_index);
    return Scaffold(
      // Persistent identity + microphone state: whatever tab is open, the user can
      // hear and see whether Baseer is listening.
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 18,
        title: Row(
          children: [
            const BaseerLogoMark(size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'app_name'.tr(),
                    style: AppTypography.section.copyWith(color: AppColors.textHi),
                  ),
                  Text(
                    announcement.name,
                    style: AppTypography.labelSmall.copyWith(color: AppColors.textLow),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Semantics(
            button: true,
            toggled: _listening,
            label: _listening ? 'الاستماع مفتوح' : 'الاستماع متوقف',
            hint: _listening ? 'انقر مرتين للإيقاف' : 'انقر مرتين للتشغيل',
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 14),
              child: InkWell(
                onTap: _toggleListening,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: ListeningPulseRing(active: _listening, size: 36),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _index,
          children: const [
            HomeScreen(),
            SnapScreen(),
            LiveAssistScreen(),
            ProfileScreen(),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: const Border(top: BorderSide(color: AppColors.border)),
          boxShadow: AppColors.elevation,
        ),
        child: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) {
          getIt<AnalyticsService>().track(
            AnalyticsService.bottomNavTabClicked,
            {'tab': value},
          );
          setState(() => _index = value);
          // Keep the microphone arbiter in step: Go Live runs its own recogniser.
          unawaited(getIt<GlobalVoiceController>().setScreen(value));
          final announcement = ScreenAnnouncements.forTab(value);
          unawaited(getIt<VoiceUiService>().announceScreen(
            announcement.name,
            summary: announcement.summary,
            options: announcement.options,
          ));
        },
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home),
            label: 'home'.tr(),
          ),
          NavigationDestination(
            icon: const Icon(Icons.photo_camera_outlined),
            selectedIcon: const Icon(Icons.photo_camera),
            label: 'snap_nscribe'.tr(),
          ),
          NavigationDestination(
            icon: const Icon(Icons.hearing_outlined),
            selectedIcon: const Icon(Icons.hearing),
            label: 'live_assist'.tr(),
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person),
            label: 'profile'.tr(),
          ),
          ],
        ),
      ),
      floatingActionButton: BlocBuilder<DevModeCubit, DevModeState>(
        builder: (context, state) => state.active
            ? FloatingActionButton.small(
                tooltip: 'console'.tr(),
                backgroundColor: AppColors.brandDark,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const DevConsoleScreen()),
                ),
                child: const Icon(Icons.developer_mode),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}
