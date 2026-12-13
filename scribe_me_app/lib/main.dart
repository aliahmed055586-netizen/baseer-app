import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'core/config/app_config.dart';
import 'core/di/injector.dart';
import 'core/services/app_logger.dart';
import 'core/storage/hive_service.dart';
import 'core/storage/prefs_service.dart';
import 'core/storage/secure_storage_service.dart';
import 'feature/auth/presentation/cubit/session_cubit.dart';

/// Entry point.
///
/// Boot order matters:
///   1. platform bindings + portrait lock
///   2. app-private storage path (kept inside the app sandbox, never shared)
///   3. preferences, Hive boxes, secure storage
///   4. DI graph (repositories, services, cubits)
///   5. session expiry hook for the production HTTP client
///   6. localisation + run
///
/// Every step is individually guarded. On real hardware these can fail for
/// device-specific reasons (Keystore entries missing after a restore, a
/// read-only or unavailable support directory, a broken preferences file) and
/// an unguarded throw here aborts `main()` *before* `runApp` — which to the user
/// is indistinguishable from the app crashing on launch. Optional state
/// therefore degrades, and a genuinely fatal failure still renders a screen
/// that says what went wrong instead of leaving a dead icon.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogger.instance.log('boot', 'starting ${AppConfig.appName}');

  try {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  } on Object catch (_) {
    // desktop/web hosts have no orientation lock
  }

  try {
    await _boot();
  } on Object catch (e, stack) {
    AppLogger.instance.error('boot', e, stack);
    runApp(_BootFailureApp(detail: '$e'));
  }
}

Future<void> _boot() async {
  Directory? supportDir;
  try {
    supportDir = await getApplicationSupportDirectory();
  } on Object catch (e) {
    AppLogger.instance.log('boot', 'support dir unavailable, using defaults: $e');
  }

  PrefsService? prefs;
  try {
    prefs = await PrefsService.create();
  } on Object catch (e) {
    AppLogger.instance.log('boot', 'preferences unavailable: $e');
  }

  final hive = HiveService();
  try {
    await hive.init(path: supportDir?.path);
  } on Object catch (e) {
    // Hive only backs the offline caches; the app runs without them.
    AppLogger.instance.log('boot', 'hive unavailable, caches disabled: $e');
  }

  final secure = SecureStorageService()..namespace = '${AppConfig.mode.name}:${AppConfig.accounts ? 'baseer-v1' : AppConfig.apiUrl}:';

  // Stable device id for the API contract (created once, stored encrypted).
  // A Keystore failure must not be fatal: the id is regenerated instead.
  try {
    final existingDeviceId = await secure.deviceId;
    if (existingDeviceId == null || existingDeviceId.isEmpty) {
      await secure.saveDeviceId('dev-${DateTime.now().microsecondsSinceEpoch}');
    }
  } on Object catch (e) {
    AppLogger.instance.log('boot', 'secure storage unavailable: $e');
  }

  // Without preferences the app cannot know its language or onboarding state,
  // so this one is genuinely required; the guarded outer scope renders the
  // failure screen.
  if (prefs == null) {
    throw StateError('preferences store unavailable');
  }

  await Injector.init(prefs: prefs, hive: hive, secure: secure);

  // When the refresh ladder is exhausted the session cubit surfaces the recovery UI.
  Injector.bindSessionExpiry(() {
    try {
      getIt<SessionCubit>().markExpired();
      AppLogger.instance.log('boot', 'session expired — recovery required');
    } on Object catch (_) {}
  });

  // Warm the version gate; in the local simulation it is a no-op.
  var version = '1.0.0';
  var buildNumber = '1';
  try {
    final info = await PackageInfo.fromPlatform();
    version = info.version;
    buildNumber = info.buildNumber;
  } on Object catch (e) {
    AppLogger.instance.log('boot', 'package info unavailable: $e');
  }
  AppLogger.instance.log('boot', 'app $version+$buildNumber');

  await EasyLocalization.ensureInitialized();

  runApp(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      fallbackLocale: const Locale('en'),
      startLocale: Locale(prefs.appLanguage),
      saveLocale: false,
      useOnlyLangCode: true,
      child: const BaseerApp(),
    ),
  );
}

/// Shown only when boot cannot continue. Deliberately dependency-free: no DI,
/// no localisation, no theme cubit — those are the things that may have failed.
class _BootFailureApp extends StatelessWidget {
  const _BootFailureApp({required this.detail});

  final String detail;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Cairo'),
      home: Scaffold(
        backgroundColor: const Color(0xFF0A0E17),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Same identity, same palette, no dependencies: the boot-failure
                // screen is what a user sees when DI and localisation are exactly
                // the things that failed, so it hard-codes its own values.
                Center(
                  child: Column(
                    children: [
                      const Icon(Icons.error_outline, size: 44, color: Color(0xFFEF4444)),
                      const SizedBox(height: 14),
                      const Text(
                        'Baseer / بصير',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFF8FAFC),
                          fontFamily: 'Cairo',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Baseer could not start',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFF8FAFC),
                    fontFamily: 'Cairo',
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Startup failed before the app could open. The details below are '
                  'also written to the device log.',
                  style: TextStyle(color: Color(0xFFCBD5E1), fontFamily: 'Cairo', height: 1.6),
                ),
                const SizedBox(height: 16),
                SelectableText(
                  detail,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
