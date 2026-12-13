import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import 'egyptian_speech_config.dart';
import 'private_gateway.dart';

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
  }) : _dio = dio ?? Dio(),
       _base = (baseUrl ?? (AppConfig.accounts ? '' : const String.fromEnvironment('TTS_PROXY_URL')))
           .trim()
           .replaceFirst(RegExp(r'/+$'), '');

  final Dio _dio;
  final String _base;
  EgyptianSpeechConfig config;
  bool enabled;
  AudioPlayer? _player;
  CancelToken? _request;
  DateTime? _retryAt;
  int _played = 0;
  int get completedChunks => _played;
  void retryPreview() => _retryAt = null;
  bool get hasProxy => gateway?.supports('tts') ?? AppConfig.validBackend(_base);
  bool get available =>
      enabled && hasProxy && (_retryAt?.isAfter(DateTime.now()) != true);

  Future<void> applyConfig(EgyptianSpeechConfig next) async {
    config = next;
  }

  Future<(List<int>, bool)?> _fetch(String text, CancelToken token) async {
    final timer = Timer(
      const Duration(milliseconds: 3200),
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
          headers: {'Cache-Control': 'no-store', if(gateway!=null) ...await gateway!.headers()},
        ),
      );
      final bytes = response.data;
      final type = response.headers.value('content-type')?.split(';').first;
      if (bytes == null ||
          bytes.length <= 44 ||
          bytes.length > 8000000 ||
          (type != 'audio/wav' && type != 'audio/mpeg'))
        return null;
      return (bytes, type == 'audio/wav');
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
        final audio = await next;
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
          await player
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
          );
          if (!active()) break;
          if (done + 1 < chunks.length) next = _fetch(chunks[done + 1], token);
          await player.play().timeout(const Duration(seconds: 65));
          if (!active()) break;
          if (player.processingState != ProcessingState.completed)
            throw StateError('playback interrupted');
          done++;
          _played++;
          // just_audio stays in playing state at end of stream. Prevent autoplay
          // on setFilePath before checking freshness of the following chunk.
          await player.pause();
        } finally {
          try {
            await file.delete();
          } on FileSystemException {
            /* already removed */
          }
        }
      }
    } on Object {
      if (active()) {
        _retryAt = DateTime.now().add(const Duration(seconds: 20));
      }
    } finally {
      if (identical(_request, token)) await stop();
    }
    return done;
  }

  Future<void> stop() async {
    _request?.cancel();
    _request = null;
    try {
      await _player?.stop();
    } on Object {
      /* engine already released */
    }
  }

  Future<void> dispose() async {
    await stop();
    await _player?.dispose();
    _dio.close(force: true);
  }
}
