import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import 'egyptian_speech_config.dart';
import 'private_gateway.dart';
import 'baseer_prompts.dart';

/// Play only through TtsService: it owns interruption, echo protection and
/// local fallback. The proxy chooses Hamsa (WAV) or Azure (MP3).
class AzureTtsPlayer {
  final PrivateGateway? gateway;
  AzureTtsPlayer({
    this.gateway,
    Dio? dio,
    String? baseUrl,
    this.config = const EgyptianSpeechConfig(),
    this.enabled = false,
    this.allowDeviceFallback = false,
  }) : _dio = dio ?? Dio(),
       _base = (baseUrl ?? (AppConfig.accounts ? '' : const String.fromEnvironment('TTS_PROXY_URL')))
           .trim()
           .replaceFirst(RegExp(r'/+$'), '');

  final Dio _dio;
  final String _base;
  EgyptianSpeechConfig config;
  bool enabled;
  bool allowDeviceFallback;
  String? lastFailure;
  // Only real playback, never an HTTP request, should arm the echo guard.
  void Function(bool)? playback;
  bool realtime = false;
  AudioPlayer? _promptPlayer;

  Future<bool> playPrompt(BaseerPrompt prompt, bool Function() current) =>
      playAsset(prompt.path, current);

  Future<bool> playAsset(String path, bool Function() current, {bool scene = false}) async {
    if (!current()) return false;
    final player = _promptPlayer ??= AudioPlayer();
    try {
      final duration = await player.setAsset(path)
          .timeout(Duration(milliseconds: scene ? 850 : 1800));
      if (!current()) return false;
      final speed = scene ? switch (config.pace) {
        SpeechPace.slow => 0.90,
        SpeechPace.normal => 1.0,
        SpeechPace.fast => 1.12,
      } : 1.0;
      if (player.speed != speed) await player.setSpeed(speed).timeout(const Duration(milliseconds: 650));
      if (!current()) return false;
      playback?.call(true);
      await player.play().timeout(playbackLimit(duration, speed));
      if (!identical(_promptPlayer, player)) return false;
      if (player.processingState != ProcessingState.completed) return false;
      await player.pause().timeout(const Duration(milliseconds: 650));
      // Expiry forbids starting stale audio; it doesn't undo audio already
      // heard. Treating a completed clip as missed would repeat it every frame.
      return scene || current();
    } on Object {
      if (current()) await _halt(player);
      return false;
    }
  }

  static Duration playbackLimit(Duration? length, double speed) =>
      (length ?? const Duration(seconds: 20)) * (1 / speed) +
          const Duration(seconds: 2);

  Future<void> _halt(AudioPlayer player) async {
    try {
      await player.stop().timeout(const Duration(milliseconds: 650));
    } on Object { /* a stalled platform stop must not block new input */ }
  }

  AudioPlayer? _player;
  CancelToken? _request;
  DateTime? _retryAt;
  int _played = 0;
  int get completedChunks => _played;
  void retryPreview() {
    _retryAt = null;
    lastFailure = null;
  }
  bool get hasProxy => gateway?.supports('tts') ?? AppConfig.validBackend(_base);
  bool get available =>
      enabled && hasProxy && (_retryAt?.isAfter(DateTime.now()) != true);

  Future<void> applyConfig(EgyptianSpeechConfig next) async {
    config = next;
  }

  Future<(List<int>, bool)?> _fetch(String text, CancelToken token) async {
    final timer = Timer(
      Duration(milliseconds: allowDeviceFallback ? (realtime ? 1600 : 3500) : 7500),
      () => token.cancel('speech deadline'),
    );
    try {
      final response = await _dio.post<List<int>>(
        gateway != null ? '${PrivateGateway.root}/tts' : '$_base/tts',
        cancelToken: token,
        data: {
          'text': text,
          'voice': config.voice.azureId,
          'rate': config.azureRate,
          'sentence_pause': config.sentencePause,
          'pitch': config.pitch,
        },
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: false,
          headers: {'Cache-Control': 'no-store', if(gateway!=null) ...await gateway!.headers().timeout(const Duration(milliseconds: 1500))},
        ),
      );
      final bytes = response.data;
      final type = response.headers.value('content-type')?.split(';').first.trim().toLowerCase();
      if (bytes == null ||
          bytes.length <= 44 ||
          bytes.length > 8000000 ||
          (type != 'audio/wav' && type != 'audio/mpeg'))
        return null;
      lastFailure = null;
      return (bytes, type == 'audio/wav');
    } on DioException catch (e) {
      if (identical(_request, token) && (!token.isCancelled || token.cancelError?.error == 'speech deadline')) {
        lastFailure = switch (e.response?.statusCode) {
          429 => 'وصلت لحد استخدام الصوت. راجع الباقة أو جرّب بعد شوية.',
          401 || 403 => 'اتأكد من تسجيل الدخول وجرب تاني.',
          _ => 'خدمة الصوت ما ردّتش. راجع الاتصال وجرب تاني.',
        };
        if (allowDeviceFallback) {
          _retryAt = DateTime.now().add(const Duration(seconds: 15));
        }
        if (e.response?.statusCode == 429) {
          _retryAt = DateTime.now().add(const Duration(minutes: 1));
        }
      }
      return null;
    } on Object {
      return null;
    } finally {
      timer.cancel();
    }
  }

  /// Number of completed chunks. Never replay the completed prefix on fallback.
  Future<int> play(List<String> chunks, bool Function() current) async {
    if (!available || chunks.isEmpty || !current()) return 0;
    final token = CancelToken();
    _request = token;
    var done = 0;
    bool active() => current() && enabled && identical(_request, token);
    try {
      var next = _fetch(chunks.first, token);
      while (active() && done < chunks.length) {
        // A scene can expire before synthesis finishes. Release the queue
        // promptly rather than blocking newer descriptions for ten seconds.
        final watch = Timer.periodic(const Duration(milliseconds: 100), (_) {
          if (!active()) token.cancel('superseded');
        });
        final (List<int>, bool)? audio;
        try {
          audio = await next;
        } finally {
          watch.cancel();
        }
        if (!active()) break;
        if (audio == null) throw StateError('speech unavailable');
        final dir = await getTemporaryDirectory();
        final wav = audio.$2;
        final file = File(
          '${dir.path}/baseer_${DateTime.now().microsecondsSinceEpoch}.${wav ? 'wav' : 'mp3'}',
        );
        try {
          await file.writeAsBytes(audio.$1);
          if (!active()) break;
          final player = _player ??= AudioPlayer();
          final duration = await player
              .setFilePath(file.path)
              .timeout(const Duration(seconds: 2));
          if (!active()) break;
          // Azure already applied the SSML rate on the server.
          await player.setSpeed(
            wav
                ? switch (config.pace) {
                    SpeechPace.slow => 0.88,
                    SpeechPace.normal => 1.0,
                    SpeechPace.fast => 1.18,
                  }
                : 1.0,
          ).timeout(const Duration(milliseconds: 650));
          if (!active()) break;
          if (done + 1 < chunks.length) next = _fetch(chunks[done + 1], token);
          playback?.call(true);
          await player.play().timeout(playbackLimit(duration, player.speed));
          if (!active()) break;
          if (player.processingState != ProcessingState.completed)
            throw StateError('playback interrupted');
          playback?.call(false);
          done++;
          _played++;
          // just_audio stays in playing state at end of stream. Prevent autoplay
          // on setFilePath before checking freshness of the following chunk.
          await player.pause().timeout(const Duration(milliseconds: 650));
        } finally {
          try {
            await file.delete();
          } on FileSystemException {
            /* already removed */
          }
        }
      }
    } on Object {
      if (active()) lastFailure ??= 'تعذّر تشغيل الصوت المصري.';
    } finally {
      if (identical(_request, token)) await stop();
    }
    return done;
  }

  Future<void> stop() async {
    _request?.cancel();
    _request = null;
    try {
      await Future.wait([
        if (_promptPlayer != null) _halt(_promptPlayer!),
        if (_player != null) _halt(_player!),
      ]);
    } on Object {
      /* engine already released */
    }
  }

  Future<void> dispose() async {
    await stop();
    await _promptPlayer?.dispose();
    await _player?.dispose();
    _dio.close(force: true);
  }
}
