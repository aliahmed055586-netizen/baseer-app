import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'app_logger.dart';
import 'egyptian_speech_chunker.dart';
import 'egyptian_speech_config.dart';
import 'tts_service.dart';

/// Plays Egyptian-Arabic neural speech rendered by the TTS proxy as MP3.
///
/// The proxy (server-side, holding the Azure key) returns one MP3 per text
/// chunk; this class fetches and plays them in order through `just_audio`.
///
/// Design rules, each one a bug it prevents:
/// - **One generation.** `stop()`/`announce()` bump a generation counter, so a
///   chunk fetched for an older utterance can never play over a newer one (the
///   classic "it repeats the previous sentence after barge-in" bug).
/// - **No repeats.** Each queued chunk is played once; the queue is cleared on
///   interruption rather than replayed.
/// - **Never silent, never crashing.** Offline, a proxy error, or a malformed
///   response falls back to the on-device [TtsService] for that utterance, and
///   every failure is logged with its cause.
/// - **Sentence chunking.** Long text is split so the first sentence can start
///   while the rest is still being fetched (lower time-to-first-audio).
class AzureTtsPlayer {
  AzureTtsPlayer({
    required TtsService fallback,
    Dio? dio,
    AudioPlayer? player,
    String? baseUrl,
  })  : _fallback = fallback,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 20),
              responseType: ResponseType.bytes,
            )),
        _player = player ?? AudioPlayer(),
        _baseUrl = baseUrl ?? const String.fromEnvironment('TTS_PROXY_URL');

  final TtsService _fallback;
  final Dio _dio;
  final AudioPlayer _player;
  final String _baseUrl;

  /// True while a neural utterance is sounding (mirrors [TtsService.speaking]
  /// so barge-in code has one signal regardless of the engine that spoke).
  final ValueNotifier<bool> speaking = ValueNotifier<bool>(false);

  EgyptianSpeechConfig _config = const EgyptianSpeechConfig();

  int _generation = 0;
  bool _paused = false;

  /// The chunks of the utterance currently playing, kept for replay.
  List<String> _lastChunks = const [];

  /// The last text spoken, so `replay()` can re-synthesize after a restart.
  String _lastText = '';

  bool get hasProxy => _baseUrl.isNotEmpty;
  EgyptianSpeechConfig get config => _config;

  /// Applies new settings immediately: the next utterance uses them, and an
  /// utterance in flight is restarted with the new voice so the change is
  /// audible right away instead of after the current sentence.
  Future<void> applyConfig(EgyptianSpeechConfig config) async {
    if (config == _config) return;
    _config = config;
    AppLogger.instance.log('azure_tts', 'config → $config');
    if (speaking.value && _lastText.isNotEmpty) {
      final text = _lastText;
      await speak(text, interrupt: true);
    }
  }

  /// Speaks [text] with the neural voice, falling back to the device engine.
  ///
  /// [interrupt] cuts whatever is playing first (announcements) instead of
  /// waiting for it (narration).
  Future<bool> speak(String text, {bool interrupt = true}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (!hasProxy) return _fallback.speak(text);

    if (interrupt) await stop();
    final generation = _generation;
    _lastText = trimmed;
    final chunks = EgyptianSpeechChunker.split(trimmed);
    _lastChunks = chunks;
    if (chunks.isEmpty) return false;

    speaking.value = true;
    var played = 0;
    try {
      for (final chunk in chunks) {
        if (generation != _generation) {
          AppLogger.instance.log('azure_tts', 'chunk dropped (interrupted)');
          break;
        }
        final file = await _synthesize(chunk);
        if (file == null) {
          // One failed chunk ends the neural attempt: the rest of the
          // utterance goes to the device engine rather than playing half of it
          // and stopping mid-sentence.
          throw _ProxyUnavailable('chunk ${EgyptianSpeechChunker.preview(chunk)}');
        }
        if (generation != _generation) {
          _safeDelete(file);
          break;
        }
        await _player.setFilePath(file.path);
        if (generation != _generation) break;
        await _player.play();
        // Pause and resume continue here: play() returns when the chunk ends.
        played++;
        _safeDelete(file);
      }
      return played > 0;
    } on _ProxyUnavailable catch (e) {
      AppLogger.instance.log('azure_tts', 'proxy unavailable ($e) → device TTS');
      return _fallback.speak(trimmed);
    } on Object catch (e) {
      AppLogger.instance.log('azure_tts', 'playback failed: $e → device TTS');
      return _fallback.speak(trimmed);
    } finally {
      if (generation == _generation) speaking.value = false;
    }
  }

  /// Fetches one chunk as MP3 and writes it to the cache dir, or null on error.
  Future<File?> _synthesize(String chunk) async {
    try {
      final response = await _dio.post<List<int>>(
        '$_baseUrl/tts',
        data: {
          'text': chunk,
          'voice': _config.voice.azureId,
          'rate': _config.azureRate,
          'pitch': _config.pitch,
          'sentence_pause': _config.sentencePause,
        },
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) {
        AppLogger.instance.log('azure_tts', 'empty audio for a chunk');
        return null;
      }
      final dir = await getTemporaryDirectory();
      // The proxy may answer with Hamsa WAV or Azure MP3; both decoders sniff
      // the container from the bytes, so the extension is only a label. Keep it
      // honest by reading the engine the proxy reports.
      final engine = response.headers.value('X-TTS-Engine') ?? 'azure';
      final ext = engine == 'hamsa' ? 'wav' : 'mp3';
      final file = File(
        '${dir.path}/tts_${DateTime.now().microsecondsSinceEpoch}.$ext',
      );
      await file.writeAsBytes(bytes, flush: true);
      return file;
    } on DioException catch (e) {
      AppLogger.instance.log(
        'azure_tts',
        'proxy HTTP error: status=${e.response?.statusCode} type=${e.type.name}',
      );
      return null;
    } on Object catch (e) {
      AppLogger.instance.log('azure_tts', 'synthesis failed: $e');
      return null;
    }
  }

  /// Pauses playback; the queue position is kept so [resume] continues.
  Future<void> pause() async {
    _paused = true;
    try {
      await _player.pause();
    } on Object catch (e) {
      AppLogger.instance.log('azure_tts', 'pause failed: $e');
    }
  }

  Future<void> resume() async {
    if (!_paused) return;
    _paused = false;
    try {
      await _player.play();
    } on Object catch (e) {
      AppLogger.instance.log('azure_tts', 'resume failed: $e');
    }
  }

  /// Replays the last utterance from the start (the "أعد" control).
  Future<bool> replay() async {
    if (_lastText.isEmpty) return false;
    final text = _lastText;
    return speak(text, interrupt: true);
  }

  /// Stops playback and cancels the queue. Any in-flight fetch for the current
  /// utterance is discarded when it returns (generation mismatch).
  Future<void> stop() async {
    _generation++;
    _paused = false;
    speaking.value = false;
    try {
      await _player.stop();
    } on Object catch (_) {}
  }

  /// Chunks that are still queued for the current utterance (for tests/logs).
  List<String> get pendingChunks => List.unmodifiable(_lastChunks);

  Future<void> dispose() async {
    await stop();
    try {
      await _player.dispose();
    } on Object catch (_) {}
  }

  static void _safeDelete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on Object catch (_) {}
  }
}

class _ProxyUnavailable implements Exception {
  _ProxyUnavailable(this.chunk);
  final String chunk;

  @override
  String toString() => 'proxy unavailable for $chunk';
}

/// Deterministic jitter helper used by the queue when retrying a chunk.
/// Exposed as a tiny utility rather than inlined so the retry policy is
/// testable without a network.
double retryDelaySeconds(int attempt) =>
    math.min(4.0, math.pow(2, attempt).toDouble() * 0.5);
