import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';

import '../storage/prefs_service.dart';

// ---------------------------------------------------------------- theme cubit
enum AppThemeMode { system, light, dark }

class ThemeState extends Equatable {
  const ThemeState(this.mode);
  final AppThemeMode mode;

  ThemeMode get materialMode => switch (mode) {
        AppThemeMode.system => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
      };

  @override
  List<Object?> get props => [mode];
}

class ThemeCubit extends Cubit<ThemeState> {
  ThemeCubit(this._prefs) : super(ThemeState(_read(_prefs)));

  final PrefsService _prefs;

  /// Dark remains the registered `darkTheme`; light is the default, so a fresh
  /// install (and `AppThemeMode.system` on a light-mode phone) starts light.
  static AppThemeMode _read(PrefsService prefs) => switch (prefs.themeMode) {
        'light' => AppThemeMode.light,
        'dark' => AppThemeMode.dark,
        _ => AppThemeMode.system,
      };

  Future<void> select(AppThemeMode mode) async {
    emit(ThemeState(mode));
    await _prefs.setThemeMode(mode.name);
  }
}

// --------------------------------------------------------- localization cubit
class LocalizationState extends Equatable {
  const LocalizationState({required this.locale, required this.descriptionLanguage});
  final Locale locale;
  final String descriptionLanguage;

  @override
  List<Object?> get props => [locale, descriptionLanguage];
}

class LocalizationCubit extends Cubit<LocalizationState> {
  LocalizationCubit(this._prefs)
      : super(LocalizationState(
          locale: Locale(_prefs.appLanguage),
          descriptionLanguage: _prefs.descriptionLanguage,
        ));

  final PrefsService _prefs;

  Future<void> changeAppLanguage(String code) async {
    emit(LocalizationState(locale: Locale(code), descriptionLanguage: state.descriptionLanguage));
    await _prefs.setAppLanguage(code);
  }

  Future<void> changeDescriptionLanguage(String code) async {
    emit(LocalizationState(locale: state.locale, descriptionLanguage: code));
    await _prefs.setDescriptionLanguage(code);
  }
}

// ---------------------------------------------------------------- haptic cubit
class HapticState extends Equatable {
  const HapticState(this.enabled);
  final bool enabled;

  @override
  List<Object?> get props => [enabled];
}

class HapticCubit extends Cubit<HapticState> {
  HapticCubit(this._prefs) : super(HapticState(_prefs.haptics));

  final PrefsService _prefs;

  Future<void> toggle(bool value) async {
    emit(HapticState(value));
    await _prefs.setHaptics(value);
  }
}

// ------------------------------------------------------ sound processing cubit
class SoundProcessingState extends Equatable {
  const SoundProcessingState(this.enabled);
  final bool enabled;

  @override
  List<Object?> get props => [enabled];
}

/// Toggles the "processing sound" cue played while an upload/AI job runs.
class SoundProcessingCubit extends Cubit<SoundProcessingState> {
  SoundProcessingCubit(this._prefs) : super(SoundProcessingState(_prefs.processingSound));

  final PrefsService _prefs;

  Future<void> toggle(bool value) async {
    emit(SoundProcessingState(value));
    await _prefs.setProcessingSound(value);
  }
}
