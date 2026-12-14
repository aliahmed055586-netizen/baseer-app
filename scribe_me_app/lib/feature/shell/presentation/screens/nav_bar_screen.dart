import '../../../../core/services/speech_service.dart';
import '../../../../core/services/azure_tts_player.dart';
import '../../../../core/services/baseer_prompts.dart';
import '../../../../core/services/permission_service.dart';
import '../../../profile/presentation/widgets/egyptian_voice_settings_card.dart';
import 'dart:async';
import '../../../auth/presentation/cubit/session_cubit.dart';
import 'dart:io';
import '../../../../core/voice/phone_assistant.dart';
import '../../../../core/services/tts_service.dart';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/cubit/dev_mode_cubit.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/services/app_logger.dart';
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

class _NavBarScreenState extends State<NavBarScreen>
    with WidgetsBindingObserver {
  bool _background = false;
  int _index = 0;
  StreamSubscription<String>? _shareSub;
  final _bridge = getIt<PlatformBridge>();

  bool _switchingMic = false;
  late final _assistant = PhoneAssistant(getIt<GlobalVoiceController>(), getIt<SpeechService>(),
      getIt<TtsService>(), _bridge, () => mounted && context.read<SessionCubit>().state.isAuthenticated);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    getIt<SpeechService>().failure.addListener(_recognitionFailed);
    if (AppConfig.standalone) _index = 2;
    _consumeShareIntents();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initVoiceNavigation());
  }

  // A tab switch made under a pushed Settings page or help sheet is invisible.
  // Only unwind as far as this signed-in shell, never through the auth gate.
  bool get _canNavigate => mounted && !_background &&
      (!AppConfig.accounts || context.read<SessionCubit>().state.isAuthenticated);

  bool _showShell() {
    if (!_canNavigate) return false;
    final shell = ModalRoute.of(context);
    if (shell == null || !shell.isActive) return false;
    if (!shell.isCurrent) {
      Navigator.of(context).popUntil((route) => route == shell || route.isFirst);
    }
    return shell.isCurrent;
  }

  Future<void> _back() async {
    if (!mounted || _background) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      await Navigator.of(context).maybePop();
    } else if (_index != 0) {
      await _navigateToScreen('home');
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final tab = ScreenAnnouncements.forTab(_index);
    await getIt<VoiceUiService>().announceScreen(tab.name, summary: tab.summary, options: tab.options);
  }

  Future<void> _chooseSpeech() async {
    final prefs = getIt<PrefsService>();
    if (!AppConfig.accounts || prefs.speechChosen || !mounted) return;
    final voice = getIt<VoiceUiService>();
    if (!voice.screenReader) unawaited(voice.announce(BaseerPrompt.choice.text));
    final cloud = await showDialog<bool>(context: context, barrierDismissible: false, builder: (dialog) => PopScope(canPop: false, child: AlertDialog(
      scrollable: true,
      title: const Text('اختار صوت القراءة والوصف'),
      content: const Text('صوت التنقّل مسجّل على الجهاز. الصوت المصري للردود المتغيّرة مختلف، وبيبعت النص المنطوق بما فيه محتوى الملفات لخدمة الصوت عبر الإنترنت، وبيستهلك من باقتك. لو الخدمة وقفت هننبّهك بتسجيل مصري بدل تغيير الصوت. تنبيهات الخطر العاجلة اللي ملهاش تسجيل مطابق بتستخدم صوت الجهاز فورًا. تقدر تغيّر اختيارك من إعدادات الصوت.'),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('أوافق، استخدم الصوت المصري')),
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('صوت الجهاز • أسرع من غير انتظار السحابة')),
      ],
    )));
    if (!mounted) return;
    if (cloud != null) {
      getIt<AzureTtsPlayer>().enabled = cloud;
      await prefs.setCloudSpeech(cloud);
    }
    if (mounted && !_background && _index == 0) {
      unawaited(voice.announceScreen('الرئيسية'));
    }
  }

  /// Wires app-wide voice navigation: the controller asks this shell to switch
  /// tabs, the shell feeds it the live app state, and the AI action executor runs
  /// whatever the model decided the user wanted.
  Future<void> _initVoiceNavigation() async {
    if (!mounted) return;
    final controller = getIt<GlobalVoiceController>();
    controller.onNavigateTab = (index) {
      if (!_showShell()) return;
      setState(() => _index = index);
      unawaited(controller.setScreen(index));
    };
    controller.onDocumentCommand = _handleDocumentCommand;
    controller.onDocumentStop = context.read<ScanCubit>().stopReading;
    controller.contextProvider = _voiceContext;
    controller.router = getIt<AiActionRouter>();
    controller.executor = _buildActionExecutor();
    // The camera tab shares this recogniser, so its phrases come back here.
    //
    // Deliberately not gated on the current tab: "اشرح" must work from anywhere.
    // Live Assist decides what it can actually do with it (explain the running
    // camera, or say the camera is not on) instead of the shell guessing.
    final liveBridge = getIt<LiveAssistBridge>();
    controller.onBack = _back;
    controller.onCamera = (start) async {
      if (!mounted || _background) return;
      if (start) {
        await _navigateToScreen('live');
        await WidgetsBinding.instance.endOfFrame;
      }
      if (!_canNavigate || (start && (_index != 2 || ModalRoute.of(context)?.isCurrent != true))) return;
      await liveBridge.camera?.call(start);
    };
    controller.onCapturePage = () async {
      if (!_showShell()) return;
      await _navigateToScreen('home');
      if (mounted && !_background) await context.read<ScanCubit>().captureDocumentPage(fromCamera: true);
    };
    controller.onVoiceSettings = () async {
      if (!_showShell()) return;
      await showModalBottomSheet<void>(context: context, isScrollControlled: true,
        useSafeArea: true, showDragHandle: true,
        builder: (_) => const SingleChildScrollView(child: EgyptianVoiceSettingsCard()));
    };
    controller.onLiveVoice = (transcript) async {
      final handler = liveBridge.onSpokenText;
      if (handler == null) {
        AppLogger.instance.log(
          'voice',
          'camera request but Live Assist is not wired',
        );
        await getIt<VoiceUiService>().announce(
          'المساعد المباشر مش شغال دلوقتي. افتح شاشة الكاميرا وجرب تاني.',
        );
        return;
      }
      await handler(transcript);
    };
    controller.onLiveStop = () async => liveBridge.onStopSpoken?.call();
    await controller.setScreen(_index);
    if (!mounted) return;
    await _chooseSpeech();
    if (mounted && !getIt<AzureTtsPlayer>().enabled) {
      unawaited(getIt<TtsService>().init());
    }
    if (!mounted || _background) return;
    if (controller.enabled && !await getIt<PermissionService>().ensureMicrophone()) {
      if (mounted && !_background) _micHelp();
      return;
    }
    if (!mounted || _background) return;
    await controller.start();
    if (mounted && controller.enabled && !controller.started && !_background) _micHelp();
  }

  void _recognitionFailed() {
    if (mounted && !_background && getIt<SpeechService>().failure.value != null) _micHelp();
  }

  void _micHelp() {
    final code = getIt<SpeechService>().failure.value;
    final hint = code?.startsWith('error_language_') == true
        ? 'نزّل اللغة العربية في خدمة التعرّف على الكلام، وبعدها اضغط الميكروفون.'
        : 'راجع إذن الميكروفون وخدمة التعرّف على الكلام، وبعدين اضغط الميكروفون.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(hint),
      action: SnackBarAction(label: 'إعدادات الجهاز', onPressed: () => getIt<PermissionService>().openSettings()),
    ));
  }

  /// The live state sent with every AI request, so the model can resolve "ده" and
  /// "شغّله" instead of guessing.
  VoiceAppContext _voiceContext() {
    final scan = context.read<ScanCubit>().state;
    final bridge = getIt<LiveAssistBridge>();
    const tabNames = ['home', 'scan', 'live', 'profile'];
    final screen = _index >= 0 && _index < tabNames.length
        ? tabNames[_index]
        : 'unknown';
    return VoiceAppContext(
      screen: screen,
      hasDocument: scan.pageTexts.isNotEmpty,
      pageCount: scan.pageTexts.length,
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
        if (enabled) {
          await WidgetsBinding.instance.endOfFrame;
          if (!_canNavigate || _index != 2 || ModalRoute.of(context)?.isCurrent != true) return;
        }
        final handler = bridge.walkingMode;
        if (handler == null) {
          await getIt<VoiceUiService>().announce(
            'المساعد المباشر لسه مش جاهز، جرب تاني.',
          );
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
            AppLogger.instance.log(
              'voice',
              'unknown document control "$control"',
            );
        }
      }
      ..onSummarize = () async {
        if (!mounted) return;
        await context.read<ScanCubit>().summarizeDocument();
      }
      ..onAskVision = (question) async {
        final handler = bridge.askVision;
        if (handler == null) {
          await getIt<VoiceUiService>().announce(
            'المساعد المباشر لسه مش جاهز، جرب تاني.',
          );
          return;
        }
        await handler(question);
      }
      ..onAnswerQuestion = (question) async {
        if (!mounted) return;
        await context.read<ScanCubit>().answerAboutDocument(question);
      };
    return executor;
  }

  /// Switches to a tab by name, or pushes the route for screens that are not tabs.
  Future<void> _navigateToScreen(String screen) async {
    if (!_showShell()) return;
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
    Navigator.of(context).pushNamed(route);
  }

  /// Hands-free document actions, spoken by the cubit itself where it has more
  /// context than the shell (which document is open, how many pages).
  Future<void> _handleDocumentCommand(VoiceCommand command) async {
    if (!mounted) return;
    final scan = context.read<ScanCubit>();
    final page = AppVoiceParser.pageNumber(command.transcript);
    if (page != null)
      return scan.goToPage(page == -1 ? scan.state.pageTexts.length : page);
    if (AppVoiceParser.prepareBook(command.transcript))
      return scan.prepareBook();
    switch (command.type) {
      case VoiceCommandType.pickDocument:
        await _navigateToScreen('home');
        if (!mounted || _background) return;
        await scan.pickAndUpload(ScannedFileType.pdf);
      case VoiceCommandType.pickImage:
        await _navigateToScreen('home');
        if (!mounted || _background) return;
        await scan.captureDocumentPage(fromCamera: false);
      case VoiceCommandType.resume:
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
        AppLogger.instance.log(
          'voice',
          'unhandled document command ${command.type.name}',
        );
    }
  }

  // A recovery gesture must never double as a message confirmation or
  // interrupt the assistant's protected read-back / pending command.
  Future<void> _retryMic() async {
    final controller = getIt<GlobalVoiceController>();
    if (_switchingMic || controller.conversationActive || _assistant.value) return;
    _switchingMic = true;
    try {
      if (!await getIt<PermissionService>().ensureMicrophone()) {
        if (mounted && !_background) _micHelp();
        return;
      }
      if (!mounted || _background || _assistant.value) return;
      await Future.wait([controller.stop(), getIt<VoiceUiService>().stop()]);
      if (!mounted || _background || _assistant.value) return;
      controller.enabled = true;
      await controller.start();
      if (!mounted || _background) return;
      if (!controller.started) {
        _micHelp();
        return;
      }
      await getIt<PrefsService>().setGlobalVoice(true);
      if (!mounted || _background) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        duration: Duration(seconds: 3),
        content: Text('الاستماع التلقائي شغّال. اضغط الميكروفون مرة لإيقافه.'),
      ));
    } finally {
      _switchingMic = false;
    }
  }

  Future<void> _toggleListening() async {
    final controller = getIt<GlobalVoiceController>();
    if (_switchingMic || controller.conversationActive) return;
    _switchingMic = true;
    try {
      if (_assistant.value) await _assistant.stop();
      if (!controller.listening && !await getIt<PermissionService>().ensureMicrophone()) {
        if (mounted) _micHelp();
        return;
      }
      if (!mounted || _background) return;
      await controller.toggle();
      if (mounted && !controller.started && getIt<SpeechService>().lastError != null) _micHelp();
      await getIt<PrefsService>().setGlobalVoice(controller.enabled);
    } finally {
      _switchingMic = false;
    }
  }

  /// Files shared into Baseer from other apps (ACTION_SEND) land here.
  Future<void> _consumeShareIntents() async {
    if (!(Platform.isAndroid || Platform.isIOS)) return;
    final cubit = context.read<ScanCubit>();
    try {
      final pdf = await _bridge.takeSharedPdf();
      if (pdf != null && pdf.isNotEmpty) {
        setState(() => _index = 0);
        await getIt<GlobalVoiceController>().setScreen(0);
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final voice = getIt<GlobalVoiceController>();
    if (!_background &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _background = true;
      _assistant.background = true;
      if (_assistant.value) return;
      unawaited(context.read<ScanCubit>().stopReading());
      unawaited(voice.stop());
      unawaited(getIt<VoiceUiService>().stop());
    } else if (_background && state == AppLifecycleState.resumed) {
      _background = false;
      _assistant.background = false;
      if (_assistant.value) return;
      if (voice.enabled) unawaited(_resumeVoice(voice));
    }
  }

  Future<void> _resumeVoice(GlobalVoiceController voice) async {
    await voice.start();
  }

  @override
  void dispose() {
    getIt<SpeechService>().failure.removeListener(_recognitionFailed);
    WidgetsBinding.instance.removeObserver(this);
    _assistant.dispose();
    _shareSub?.cancel();
    getIt<LiveAssistBridge>().detach();
    final controller = getIt<GlobalVoiceController>()
      ..contextProvider = null
      ..onNavigateTab = null
      ..onLiveVoice = null
      ..onBack = null
      ..onCamera = null
      ..onCapturePage = null
      ..onVoiceSettings = null
      ..onLiveStop = null
      ..onDocumentStop = null
      ..onDocumentCommand = null
      ..executor = null;
    unawaited(controller.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabTitle = [
      'home',
      'snap_nscribe',
      'live_assist',
      'profile',
    ][_index].tr();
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
              child: Text(
                AppConfig.plusPreview && _index == 0 ? AppConfig.previewTitle : tabTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.section.copyWith(
                  color: AppColors.textHiOf(context),
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(tooltip: 'اسمع الأوامر الصوتية',
            icon: const Icon(Icons.record_voice_over_rounded),
            onPressed: () => getIt<VoiceUiService>().announce(BaseerPrompt.help.text, force: true)),
          ValueListenableBuilder<bool>(
            valueListenable: getIt<SpeechService>().listeningState,
            builder: (context, active, _) => Semantics(
              container: true,
              excludeSemantics: true,
              toggled: active,
              label: 'mic_toggle'.tr(),
              hint: 'ضغطة لأمر واحد أو للإيقاف. ضغطة مطوّلة للاستماع التلقائي',
              onLongPress: _retryMic,
              onTap: _toggleListening,
              child: IconButton.filledTonal(
                tooltip: 'ضغطة لأمر واحد أو للإيقاف، وضغطة مطوّلة للاستماع التلقائي',
                onLongPress: _retryMic,
                iconSize: 28,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(active ? Icons.mic : Icons.mic_off_outlined),
                onPressed: _toggleListening,
              ),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _index,
          children: [
            TickerMode(enabled: _index == 0, child: HomeScreen(assistant: _assistant, startWalking: () async {
              await _navigateToScreen('live');
              if (!mounted || _index != 2) return;
              await getIt<LiveAssistBridge>().walkingMode?.call(true);
            })),
            TickerMode(enabled: _index == 1, child: const SnapScreen()),
            TickerMode(enabled: _index == 2, child: const LiveAssistScreen()),
            TickerMode(enabled: _index == 3, child: const ProfileScreen()),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.surfaceOf(context),
          border: Border(top: BorderSide(color: AppColors.borderOf(context))),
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
            unawaited(
              getIt<VoiceUiService>().announceScreen(
                announcement.name,
                summary: announcement.summary,
                options: announcement.options,
              ),
            );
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
              label: 'nav_snap'.tr(),
              tooltip: 'snap_nscribe'.tr(),
            ),
            NavigationDestination(
              icon: const Icon(Icons.hearing_outlined),
              selectedIcon: const Icon(Icons.hearing),
              label: 'nav_live'.tr(),
              tooltip: 'live_assist'.tr(),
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
                  MaterialPageRoute<void>(
                    builder: (_) => const DevConsoleScreen(),
                  ),
                ),
                child: const Icon(Icons.developer_mode),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}
