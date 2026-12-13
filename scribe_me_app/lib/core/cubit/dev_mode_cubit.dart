import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../config/app_config.dart';
import '../services/app_logger.dart';
import '../storage/prefs_service.dart';

/// Connection target for the data layer. `mock` keeps the app fully functional
/// offline; `dev`/`prod` hit the self-hosted HTTP contract.
class DevModeState extends Equatable {
  const DevModeState({
    required this.active,
    required this.mode,
    this.authenticated = false,
    this.lastError,
  });

  final bool active;
  final AppMode mode;
  final bool authenticated;
  final String? lastError;

  String get baseUrl => switch (mode) {
        AppMode.mock => 'mock://local-simulation',
        AppMode.dev => AppConfig.devBaseUrl,
        AppMode.prod => AppConfig.prodBaseUrl,
      };

  String get liveKitUrl => mode == AppMode.dev ? AppConfig.devLiveKitWs : AppConfig.prodLiveKitWs;

  DevModeState copyWith({
    bool? active,
    AppMode? mode,
    bool? authenticated,
    String? lastError,
    bool clearError = false,
  }) =>
      DevModeState(
        active: active ?? this.active,
        mode: mode ?? this.mode,
        authenticated: authenticated ?? this.authenticated,
        lastError: clearError ? null : (lastError ?? this.lastError),
      );

  @override
  List<Object?> get props => [active, mode, authenticated, lastError];
}

/// PIN-gated developer console state: server switching (mock/dev/prod) and the
/// surfaced diagnostics used by the in-app console screen.
class DevModeCubit extends Cubit<DevModeState> {
  DevModeCubit(this._prefs)
      : super(DevModeState(active: _prefs.devModeActive, mode: _parse(_prefs.serverMode)));

  final PrefsService _prefs;

  static AppMode _parse(String raw) => switch (raw) {
        'prod' => AppMode.prod,
        'dev' => AppMode.dev,
        _ => AppMode.mock,
      };

  bool unlock(String pin) {
    if (pin == AppConfig.devConsolePin) {
      emit(state.copyWith(active: true, clearError: true));
      _prefs.setDevModeActive(true);
      AppLogger.instance.log('dev', 'dev console unlocked');
      return true;
    }
    emit(state.copyWith(lastError: 'dev_mode_invalid_code'));
    return false;
  }

  Future<void> lock() async {
    emit(state.copyWith(active: false));
    await _prefs.setDevModeActive(false);
  }

  Future<void> setMode(AppMode mode) async {
    emit(state.copyWith(mode: mode, clearError: true));
    await _prefs.setServerMode(mode.name);
    AppLogger.instance.log('dev', 'data source switched to ${mode.name}');
  }

  void markAuthenticated(bool value) => emit(state.copyWith(authenticated: value));

  void reportError(String message) => emit(state.copyWith(lastError: message));
}
