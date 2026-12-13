import 'dart:collection';

import 'package:flutter/foundation.dart';

/// In-app ring-buffer logger feeding the PIN-gated Dev Console (F15).
/// Replaces the studied app's dev `ConsoleScreen` log stream.
class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  final ListQueue<String> _lines = ListQueue<String>();
  static const int _maxLines = 400;

  final ValueNotifier<List<String>> notifier = ValueNotifier<List<String>>([]);

  void log(String tag, String message) {
    if (!kDebugMode) return;
    final ts = DateTime.now().toIso8601String().substring(11, 23);
    final line = '$ts [$tag] $message';
    _lines.addLast(line);
    while (_lines.length > _maxLines) {
      _lines.removeFirst();
    }
    notifier.value = List<String>.unmodifiable(_lines);
    if (kDebugMode) {
      debugPrint(line);
    }
  }

  void info(String tag, String message) => log(tag, message);

  void error(String tag, Object error, [StackTrace? stack]) {
    log(tag, 'ERROR $error');
    if (stack != null && kDebugMode) debugPrint(stack.toString());
  }

  List<String> get lines => List<String>.unmodifiable(_lines);

  void clear() {
    _lines.clear();
    notifier.value = const <String>[];
  }

  /// Plain-text dump used by "copy logs" / "export logs" actions in the console.
  String dump() => _lines.join('\n');
}
