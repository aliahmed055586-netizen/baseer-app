import 'package:hive_flutter/hive_flutter.dart';

/// Box names used by the app (kept in one place so migrations are obvious).
class HiveBoxes {
  HiveBoxes._();
  static const String settings = 'settings_box';
  static const String profile = 'profile_box';
  static const String history = 'history_box';
  static const String chat = 'chat_box';
  static const String snap = 'snap_box';
  static const String people = 'people_box';
  static const String downloads = 'downloads_box';
}

/// Thin wrapper over Hive: opens boxes once and exposes them to the data layer.
class HiveService {
  HiveService();

  bool _initialised = false;

  Future<void> init({String? path}) async {
    if (_initialised) return;
    if (path != null) {
      Hive.init(path);
    } else {
      await Hive.initFlutter('scribe_me');
    }
    await Future.wait([
      Hive.openBox<dynamic>(HiveBoxes.settings),
      Hive.openBox<dynamic>(HiveBoxes.profile),
      Hive.openBox<dynamic>(HiveBoxes.history),
      Hive.openBox<dynamic>(HiveBoxes.people),
      Hive.openBox<dynamic>(HiveBoxes.downloads),
    ]);
    _initialised = true;
  }

  Box<dynamic> get settings => Hive.box<dynamic>(HiveBoxes.settings);
  Box<dynamic> get profile => Hive.box<dynamic>(HiveBoxes.profile);
  Box<dynamic> get history => Hive.box<dynamic>(HiveBoxes.history);
  Box<dynamic> get people => Hive.box<dynamic>(HiveBoxes.people);
  Box<dynamic> get downloads => Hive.box<dynamic>(HiveBoxes.downloads);

  /// Generic JSON cache helpers (lists of maps keyed by collection name).
  Future<void> cacheList(String collection, List<Map<String, dynamic>> items) async {
    await settings.put('cache_$collection', items);
  }

  List<Map<String, dynamic>> readList(String collection) {
    final raw = settings.get('cache_$collection');
    if (raw is List) {
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    }
    return const [];
  }

  Future<void> clearAll() async {
    for (final box in [settings, profile, history, people, downloads]) {
      await box.clear();
    }
  }
}
