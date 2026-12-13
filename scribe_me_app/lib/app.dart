import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'core/config/app_config.dart';
import 'core/cubit/dev_mode_cubit.dart';
import 'core/cubit/ui_cubits.dart';
import 'core/di/injector.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/baseer_graphics.dart';
import 'data/repositories/document_repository.dart';
import 'feature/auth/presentation/cubit/session_cubit.dart';
import 'feature/auth/presentation/screens/login_screen.dart';
import 'feature/auth/presentation/screens/sign_up_screen.dart';
import 'feature/dev_console/presentation/screens/dev_console_screen.dart';
import 'feature/home/presentation/cubit/scan_cubit.dart';
import 'feature/home/presentation/screens/file_history_screen.dart';
import 'feature/live_assist/presentation/screens/glasses_setup_screen.dart';
import 'feature/onboarding/presentation/screens/onboarding_screens.dart';
import 'feature/people/presentation/screens/guided_camera_screen.dart';
import 'feature/people/presentation/screens/people_screen.dart';
import 'feature/profile/presentation/screens/profile_screen.dart';
import 'feature/profile/presentation/screens/settings_screen.dart';
import 'feature/profile/presentation/screens/subscription_screen.dart';
import 'feature/shell/presentation/screens/nav_bar_screen.dart';
import 'feature/support/presentation/screens/support_screens.dart';
import 'core/services/document_extraction_service.dart';
import 'core/services/tts_service.dart';
import 'core/services/voice_ui_service.dart';
import 'core/voice/screen_announcements.dart';

/// Root widget: global cubit providers, localisation, theming and the route table.
class BaseerApp extends StatelessWidget {
  const BaseerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider<SessionCubit>.value(value: getIt<SessionCubit>()),
        BlocProvider<DevModeCubit>.value(value: getIt<DevModeCubit>()),
        BlocProvider<ThemeCubit>.value(value: getIt<ThemeCubit>()),
        BlocProvider<LocalizationCubit>.value(
          value: getIt<LocalizationCubit>(),
        ),
        BlocProvider<HapticCubit>.value(value: getIt<HapticCubit>()),
        BlocProvider<SoundProcessingCubit>.value(
          value: getIt<SoundProcessingCubit>(),
        ),
        BlocProvider<ScanCubit>(
          create: (_) => ScanCubit(
            getIt<DocumentRepository>(),
            getIt<DocumentExtractionService>(),
            getIt<TtsService>(),
            getIt<VoiceUiService>(),
          ),
        ),
      ],
      child: BlocBuilder<ThemeCubit, ThemeState>(
        builder: (context, themeState) => MaterialApp(
          title: 'Baseer',
          navigatorKey: _navigator,
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: themeState.materialMode,
          localizationsDelegates: context.localizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          routes: _routes,
          initialRoute: '/boot',
          // Screens announce themselves as they appear, from the router rather
          // than from each screen, so a new screen cannot forget to.
          navigatorObservers: [
            VoiceNavigatorObserver(
              (announcement) => getIt<VoiceUiService>().announceScreen(
                announcement.name,
                summary: announcement.summary,
                options: announcement.options,
              ),
            ),
          ],
          builder: (context, child) {
            getIt<VoiceUiService>().screenReader =
                MediaQuery.accessibleNavigationOf(context);
            return BlocListener<SessionCubit, SessionState>(
              listenWhen: (old, next) => old.status != next.status,
              listener: (context, session) {
                if (session.isExpired ||
                    session.status == SessionStatus.unauthenticated) {
                  context.read<ScanCubit>().clearSession();
                }
                if (session.isExpired) {
                  _navigator.currentState?.pushNamedAndRemoveUntil(
                    SessionRecoveryScreen.route,
                    (_) => false,
                  );
                }
              },
              child: MediaQuery.withClampedTextScaling(
                minScaleFactor: 0.9,
                maxScaleFactor: 2.0,
                child: AppConfig.demo
                    ? Banner(
                        message: 'DEMO',
                        location: BannerLocation.topEnd,
                        child: child ?? const SizedBox.shrink(),
                      )
                    : child ?? const SizedBox.shrink(),
              ),
            );
          },
        ),
      ),
    );
  }

  static final _navigator = GlobalKey<NavigatorState>();

  static final Map<String, WidgetBuilder> _routes = {
    '/boot': (_) => const _BootGate(),
    LoginScreen.route: (_) => const LoginScreen(),
    SignUpScreen.route: (_) => const SignUpScreen(),
    SignUpScreen.forgotRoute: (_) => const ForgotPasswordScreen(),
    SessionRecoveryScreen.route: (_) => const SessionRecoveryScreen(),
    OnboardingFlowScreen.route: (_) => const OnboardingFlowScreen(),
    NavBarScreen.route: (_) => const NavBarScreen(),
    FileHistoryScreen.route: (_) => const FileHistoryScreen(),
    SettingsScreen.route: (_) => const SettingsScreen(),
    PeopleScreen.route: (_) => const PeopleScreen(),
    GuidedCameraScreen.route: (_) => const GuidedCameraScreen(),
    GlassesSetupScreen.route: (_) => const GlassesSetupScreen(),
    ContactUsScreen.route: (_) => const ContactUsScreen(),
    AboutUsScreen.route: (_) => const AboutUsScreen(),
    DevConsoleScreen.route: (_) => const DevConsoleScreen(),
    SubscriptionScreen.route: (_) => const SubscriptionScreen(),
    ProfileScreen.route: (_) => const ProfileScreen(),
  };
}

/// Decides the first screen from persisted session + onboarding state, and
/// honours the force-update gate when the active backend demands it.
class _BootGate extends StatefulWidget {
  const _BootGate();

  @override
  State<_BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<_BootGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _decide());
  }

  Future<void> _decide() async {
    final session = context.read<SessionCubit>();
    if (AppConfig.standalone) {
      Navigator.of(context).pushReplacementNamed(NavBarScreen.route);
      return;
    }
    await session.bootstrap();
    if (!mounted) return;

    if (session.state.isExpired) return;
    if (session.state.isAuthenticated) {
      Navigator.of(context).pushReplacementNamed(NavBarScreen.route);
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacementNamed(LoginScreen.route);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    // The launch experience: emblem, wordmark, and an announced status, instead
    // of a bare spinner on a blank page.
    body: BaseerSplash(label: 'restoring_session'.tr()),
  );
}
