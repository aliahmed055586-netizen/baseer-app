import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/media_models.dart';
import '../services/app_logger.dart';
import '../services/tts_service.dart';

/// Contract every realtime engine implements: the Live Assist screen and its
/// cubit only ever talk to this, so the transport (LiveKit SFU, or the local
/// simulation used by the mock backend) is interchangeable.
abstract class LiveAssistEngine {
  /// Session lifecycle events (connect, uplink quality, timeout, end).
  Stream<LiveSessionEvent> get events;

  /// Narration text the assistant speaks, with the scene context that produced it.
  Stream<NarrationBeat> get beats;

  bool get isMicEnabled;
  bool get isScreenSharing;
  bool get isVideoEnabled;

  Future<void> connect({required String roomName, required String token, required String url});
  Future<void> startMicrophone();
  Future<void> setMicrophoneEnabled(bool enabled);
  Future<void> startScreenShare();
  Future<void> stopScreenShare();
  Future<void> startGlassesVideo();
  Future<void> stopGlassesVideo();
  Future<String?> takeRecording();
  Future<void> dispose();
}

/// One spoken narration beat with the elapsed session time it belongs to.
class NarrationBeat {
  const NarrationBeat({
    required this.text,
    required this.elapsedSeconds,
    this.priority = false,
    this.source = 'scene',
  });

  final String text;
  final int elapsedSeconds;

  /// `true` for safety-critical notices (obstacles, screen-share changes…).
  final bool priority;
  final String source;
}

/// Local realtime engine: drives a believable assistive session without a server
/// or SFU — narration beats, uplink quality changes, screen-share transitions and
/// recording hand-off, all timed from a single session clock.
class SimulatedLiveAssistEngine implements LiveAssistEngine {
  SimulatedLiveAssistEngine(
    this._tts, {
    this.personality = 'default',
    this.speed = 'default',
    this.language = 'en',
  });

  final TtsService _tts;
  final String personality;
  final String speed;

  /// Narration language ('ar' / 'en'). The simulated scene script is *spoken* by
  /// the platform voice, so it has to match the locale the user hears: an Arabic
  /// voice reading English sentences is silent or rejected by the engine.
  final String language;

  bool get _arabic => language.startsWith('ar');
  String get _locale => _arabic ? 'ar' : 'en';

  final _events = StreamController<LiveSessionEvent>.broadcast();
  final _beats = StreamController<NarrationBeat>.broadcast();
  Timer? _clock;
  Timer? _uplinkTimer;
  final _random = Random(7);
  int _seconds = 0;
  int _beatIndex = 0;
  bool _mic = false;
  bool _screen = false;
  bool _video = false;
  bool _uplinkDegraded = false;
  bool _disposed = false;

  @override
  Stream<LiveSessionEvent> get events => _events.stream;

  @override
  Stream<NarrationBeat> get beats => _beats.stream;

  @override
  bool get isMicEnabled => _mic;

  @override
  bool get isScreenSharing => _screen;

  @override
  bool get isVideoEnabled => _video;

  static const List<String> _sceneScript = [
    'A door opens ahead and to your left, about two metres away.',
    'You are approaching a table; its edge is at waist height, slightly to the right.',
    'There is printed text in front of you: a heading that reads "Key requirements".',
    'A person has entered the room and is standing near the window.',
    'The floor is clear for the next few steps.',
    'On your right there is a chair pulled out from the table — watch your step.',
    'The screen now shows a table with three columns and eight rows.',
    'A notification has appeared at the top of the screen: a new message received.',
    'The path curves gently to the left and continues between two planters.',
    'You have reached the end of the corridor; the exit is directly ahead.',
  ];

  /// Same beats, same order, in Arabic — the mock stream stands in for a backend
  /// that would return descriptions in the session language.
  static const List<String> _sceneScriptAr = [
    'يُفتح باب أمامك وعلى يسارك، على بعد مترين تقريبًا.',
    'أنت تقترب من طاولة؛ حافتها عند مستوى خصرك، إلى يمينك قليلًا.',
    'أمامك نص مطبوع: عنوان مكتوب عليه «المتطلبات الأساسية».',
    'دخل شخص إلى الغرفة ويقف قرب النافذة.',
    'الأرضية خالية للخطوات القليلة القادمة.',
    'على يمينك كرسي مسحوب من الطاولة — انتبه لخطوك.',
    'تعرض الشاشة الآن جدولًا بثلاثة أعمدة وثمانية صفوف.',
    'ظهر إشعار في أعلى الشاشة: رسالة جديدة.',
    'ينحني الممر بلطف إلى اليسار ويمتد بين أصيصين.',
    'وصلت إلى نهاية الممر؛ المخرج أمامك مباشرة.',
  ];

  /// Beats that need to interrupt (obstacles / wayfinding), by index.
  static const Set<int> _priorityIndexes = {5, 9};

  @override
  Future<void> connect({
    required String roomName,
    required String token,
    required String url,
  }) async {
    AppLogger.instance.log('live', 'simulated connect → $roomName');
    _events.add(const LiveSessionEvent(LiveSessionEventType.connecting));
    await Future<void>.delayed(const Duration(milliseconds: 600));
    _events.add(LiveSessionEvent(LiveSessionEventType.connected, message: roomName));

    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    _uplinkTimer = Timer.periodic(const Duration(seconds: 9), (_) => _flapUplink());
  }

  void _onTick() {
    _seconds++;
    final cadence = switch (speed) {
      'fast' => 5,
      'very_fast' => 3,
      _ => 7,
    };
    if (_seconds % cadence == 0) {
      _emitBeat();
    }
    if (_seconds % 30 == 0) {
      _events.add(LiveSessionEvent(
        LiveSessionEventType.connected,
        data: {'elapsed': _seconds, 'heartbeat': true},
      ));
    }
  }

  void _flapUplink() {
    if (_disposed) return;
    if (_uplinkDegraded) {
      _uplinkDegraded = false;
      _events.add(const LiveSessionEvent(LiveSessionEventType.uplinkRecovered));
    } else if (_random.nextBool()) {
      _uplinkDegraded = true;
      _events.add(LiveSessionEvent(
        LiveSessionEventType.uplinkDegraded,
        message: 'Packet loss ${6 + _random.nextInt(14)}%',
      ));
    }
  }

  void _emitBeat() {
    if (_seconds < 3) return;
    final script = _arabic ? _sceneScriptAr : _sceneScript;
    final index = _beatIndex % script.length;
    final text = script[index];
    _beatIndex++;
    // Priority is a property of the beat, not of its wording: matching English
    // substrings left every Arabic description non-priority.
    _beats.add(NarrationBeat(
      text: text,
      elapsedSeconds: _seconds,
      priority: _priorityIndexes.contains(index),
    ));
  }

  @override
  Future<void> startMicrophone() async {
    _mic = true;
    AppLogger.instance.log('live', 'microphone publish started (simulated)');
  }

  @override
  Future<void> setMicrophoneEnabled(bool enabled) async {
    _mic = enabled;
    AppLogger.instance.log('live', 'microphone ${enabled ? 'unmuted' : 'muted'}');
  }

  @override
  Future<void> startScreenShare() async {
    _screen = true;
    await _tts.speak(
      _arabic
          ? 'مشاركة الشاشة تعمل. سأصف ما يظهر على شاشتك.'
          : 'Screen sharing is running. I will describe what is on your screen.',
      localeCode: _locale,
    );
    _beats.add(NarrationBeat(
      text: _arabic
          ? 'بدأت مشاركة الشاشة. أرى نافذة تطبيق مفتوحة على مستند.'
          : 'Screen sharing started. I can see an application window with a document open.',
      elapsedSeconds: _seconds,
      source: 'screen',
      priority: true,
    ));
  }

  @override
  Future<void> stopScreenShare() async {
    _screen = false;
    _beats.add(NarrationBeat(
      text: _arabic
          ? 'توقفت مشاركة الشاشة. أعود لوصف ما تراه الكاميرا.'
          : 'Screen sharing stopped. I am describing your camera view again.',
      elapsedSeconds: _seconds,
      source: 'screen',
    ));
  }

  @override
  Future<void> startGlassesVideo() async {
    _video = true;
    final personalityPrefix = _arabic
        ? switch (personality) {
            'chatty' => 'حسنًا، النظارة تعمل — لنبدأ. ',
            'funny' => 'النظارة جاهزة. أعدك ألا أنتقد الديكور بصوت عالٍ. ',
            'serious' => 'كاميرا النظارة تعمل. ',
            'professional' => 'كاميرا النظارة تعمل؛ أبدأ الوصف المستمر. ',
            _ => 'بدأ فيديو النظارة. ',
          }
        : switch (personality) {
            'chatty' => 'Alright, glasses are live — here we go. ',
            'funny' => 'Glasses on. I promise to only judge the decor silently. ',
            'serious' => 'Glasses camera active. ',
            'professional' => 'Glasses camera active; beginning continuous description. ',
            _ => 'Glasses video started. ',
          };
    _beats.add(NarrationBeat(
      text: _arabic
          ? '$personalityPrefix أرى المنظر من نظارتك الآن.'
          : '$personalityPrefix I can see the view from your glasses now.',
      elapsedSeconds: _seconds,
      source: 'glasses',
      priority: true,
    ));
  }

  @override
  Future<void> stopGlassesVideo() async {
    _video = false;
    _beats.add(NarrationBeat(
      text: _arabic ? 'توقف فيديو النظارة.' : 'Glasses video stopped.',
      elapsedSeconds: _seconds,
      source: 'glasses',
    ));
  }

  @override
  Future<String?> takeRecording() async {
    if (_seconds < 2) return null;
    return 'session_${DateTime.now().millisecondsSinceEpoch}';
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _clock?.cancel();
    _uplinkTimer?.cancel();
    _events.add(const LiveSessionEvent(LiveSessionEventType.ended));
    await _events.close();
    await _beats.close();
    debugPrint('[live] simulated engine disposed after ${_seconds}s');
  }
}
