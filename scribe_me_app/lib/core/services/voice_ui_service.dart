import 'dart:async';

import 'app_logger.dart';
import 'baseer_prompts.dart';
import 'tts_service.dart';

/// The app-wide spoken UI layer.
///
/// Every screen talks through this, so a blind user hears what a sighted user
/// would see: controls announce their name, role and state when touched, and
/// screens announce themselves with the actions available. Announcements
/// *interrupt* each other — a queued label describing a control the user has
/// already left is worse than silence.
class VoiceUiService {
  VoiceUiService({TtsService? tts}) : _tts = tts ?? TtsService() {
    current = this;
  }

  /// The instance shared UI components speak through.
  ///
  /// Set from the constructor rather than from DI so a component can never be
  /// built before the service exists, and so widget tests get spoken feedback
  /// without wiring a container.
  static VoiceUiService? current;

  final TtsService _tts;

  /// Arabic, always: the spoken UI is for the Arabic audience this app targets.
  static const String locale = 'ar';

  bool enabled = true;
  // Silence only redundant UI prompts, never reading, explicit replies or alerts.
  bool screenReader = false;
  String get lastOutput => _tts.lastOutput;

  int _spoken = 0;
  int _generation = 0;
  int _interruptions = 0;
  String? _lastSpoken;

  int get spokenCount => _spoken;
  int get interruptionCount => _interruptions;
  String? get lastSpoken => _lastSpoken;

  /// Says [text], cutting off whatever was being said.
  ///
  /// [force] bypasses the enable flag — used for confirmations of the flag itself
  /// ("تم إيقاف النطق التلقائي"), which would otherwise be inaudible.
  Future<void> announce(
    String text, {
    bool interrupt = true,
    bool force = false,
  }) async {
    final message = text.trim();
    if (message.isEmpty) return;
    if (!enabled && !force) return;
    final generation = ++_generation;
    if (interrupt) {
      _interruptions++;
      try {
        await _tts.stop();
      } on Object catch (e) {
        AppLogger.instance.log('voiceui', 'stop before announce failed: $e');
      }
    }
    // A newer announcement arrived while we were stopping: this one is stale.
    if (generation != _generation) return;
    _spoken++;
    _lastSpoken = message;
    AppLogger.instance.log('voiceui', 'announce: ${message.length} chars');
    try {
      await _tts.speak(message, localeCode: locale);
    } on Object catch (e) {
      AppLogger.instance.log('voiceui', 'announce failed: $e');
    }
  }

  /// A control the user just touched: name, role, and state when it has one.
  ///
  /// "مفتاح وضع المشي، مفتاح، مفعّل" is what makes a switch usable without
  /// sight — hearing only the name leaves the current state unknown.
  Future<void> announceControl(
    String name, {
    String? role,
    bool? toggled,
    bool? selected,
    bool enabled = true,
    String? value,
  }) {
    if (screenReader) return Future<void>.value();
    final parts = <String>[name.trim()];
    if (role != null && role.trim().isNotEmpty) parts.add(role.trim());
    if (toggled != null) parts.add(toggled ? 'مفعّل' : 'غير مفعّل');
    if (selected != null) parts.add(selected ? 'محدّد' : 'غير محدّد');
    if (value != null && value.trim().isNotEmpty) parts.add(value.trim());
    if (!enabled) parts.add('غير متاح الآن');
    return announce(parts.join('، '));
  }

  /// A screen or tab, with its main actions listed.
  Future<void> announceScreen(
    String name, {
    String? summary,
    List<String> options = const [],
  }) {
    if (screenReader) return Future<void>.value();
    final clip = BaseerPrompt.screens[name.trim()];
    if (clip != null && _tts.hasPrompts) return announce(clip.text);
    final parts = <String>[name.trim()];
    if (summary != null && summary.trim().isNotEmpty) parts.add(summary.trim());
    if (options.isNotEmpty) {
      parts.add('الخيارات المتاحة: ${options.join('، ')}');
    }
    return announce(parts.join('. '));
  }

  /// Arabic comma + space, written as an escape so no tooling can mangle it.
  static const String listSeparator = '\u060C ';

  /// The actions that became available after something happened (upload finished,
  /// document opened) — the user must not have to explore to find them.
  Future<void> announceOptions(List<String> options, {String? heading}) async {
    if (screenReader || options.isEmpty) return;
    final prefix = heading == null || heading.trim().isEmpty
        ? ''
        : '${heading.trim()} ';
    await announce('${prefix}الخيارات المتاحة: ${options.join(listSeparator)}');
  }

  /// Interrupt everything being said (used by the global "توقف" command).
  Future<void> stop() async {
    _generation++;
    try {
      await _tts.stop();
    } on Object catch (e) {
      AppLogger.instance.log('voiceui', 'stop failed: $e');
    }
  }
}
