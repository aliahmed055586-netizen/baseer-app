/// Shared, dependency-free form validators + text helpers used across features.
class Validators {
  Validators._();

  static String? email(String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return 'email_empty';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) return 'invalid_email';
    return null;
  }

  static String? required(String? value, String messageKey) =>
      (value ?? '').trim().isEmpty ? messageKey : null;

  static String? minLength(String? value, int min, String messageKey) =>
      (value ?? '').trim().length < min ? messageKey : null;

  static String? age(String? value) {
    final v = int.tryParse((value ?? '').trim());
    if (v == null) return 'age_range_error';
    if (v < 5 || v > 120) return 'age_range_error';
    return null;
  }

  static String? url(String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return 'invalid_video_link';
    final uri = Uri.tryParse(v);
    if (uri == null || !uri.hasScheme || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return 'invalid_video_link';
    }
    return null;
  }
}

/// Formats a duration or byte count for display in lists/cards.
class Formatters {
  Formatters._();

  static String duration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  static String seconds(int totalSeconds) => duration(Duration(seconds: totalSeconds));

  static String relative(DateTime? time, {DateTime? now}) {
    if (time == null) return '';
    final current = now ?? DateTime.now();
    final diff = current.difference(time);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 30) return '${diff.inDays}d ago';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')}';
  }
}

/// Small helpers for building consistent "title + subtitle + action" rows.
extension StringX on String {
  bool get isBlank => trim().isEmpty;

  String get capitalised =>
      isEmpty ? this : '${this[0].toUpperCase()}${substring(1)}';

  String truncate(int max) => length <= max ? this : '${substring(0, max - 1)}…';
}
