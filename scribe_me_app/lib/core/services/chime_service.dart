import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'app_logger.dart';

/// Creates the audio player. Injectable so tests can exercise the
/// backend-is-missing path without touching platform channels.
typedef ChimePlayerFactory = AudioPlayer Function(String playerId);

/// Soft, non-startling proximity chime — synthesized in memory, no audio assets.
///
/// A walking user hears this *before* the spoken warning, so it must never
/// startle: a warm ~480 Hz sine with a 30 ms fade-in and a 90 ms fade-out at
/// ~30 % amplitude, roughly 220 ms long. Hazards that are very close get two
/// quick chimes. The tone is generated as a tiny 16-bit PCM WAV at init, so it
/// works fully offline and never waits on a file or an asset bundle.
class ChimeService {
  ChimeService({ChimePlayerFactory? playerFactory})
      : _createPlayer = playerFactory ?? _defaultPlayer;

  static const int sampleRate = 22050;
  static const double frequencyHz = 480;
  static const double amplitude = 0.30;
  static const int durationMs = 220;

  /// How long the audio backend may hold up the narration chain.
  ///
  /// The chime plays on the same queue as the spoken warnings, so an audio
  /// plugin that never answers must not be able to silence them.
  static const Duration platformTimeout = Duration(seconds: 2);

  final ChimePlayerFactory _createPlayer;

  static AudioPlayer _defaultPlayer(String playerId) => AudioPlayer(playerId: playerId);

  AudioPlayer? _player;
  Uint8List? _wav;
  bool _disposed = false;

  bool get isReady => _wav != null;

  Future<void> init() async {
    if (_wav != null || _disposed) return;
    try {
      // Built first: the tone is pure Dart, so it exists even when the audio
      // backend never comes up (in which case playback degrades to silence).
      _wav = buildChimeWav();
      final player = _createPlayer('scribeme_proximity_chime');
      await player.setReleaseMode(ReleaseMode.stop).timeout(platformTimeout);
      await player.setVolume(amplitude).timeout(platformTimeout);
      _player = player;
      AppLogger.instance.log(
        'chime',
        'ready (${_wav!.length} bytes, ${frequencyHz.round()} Hz, '
            '${(amplitude * 100).round()}%)',
      );
    } on Object catch (e) {
      AppLogger.instance.log('chime', 'init failed: $e');
    }
  }

  /// Plays [times] gentle chimes (1 for NEAR, 2 for CLOSE). Never throws and
  /// never blocks the caller's speech path for longer than the tone itself.
  Future<void> play({int times = 1}) async {
    if (_disposed) return;
    if (_wav == null) await init();
    final player = _player;
    final wav = _wav;
    if (player == null || wav == null) return;
    try {
      for (var i = 0; i < times; i++) {
        await player.stop().timeout(platformTimeout);
        await player.play(BytesSource(wav), volume: amplitude).timeout(platformTimeout);
        if (i + 1 < times) {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
      }
      AppLogger.instance.log('chime', 'played x$times');
    } on Object catch (e) {
      AppLogger.instance.log('chime', 'play failed: $e');
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    try {
      await _player?.dispose();
    } on Object catch (_) {}
    _player = null;
  }

  /// Builds the WAV: 44-byte canonical header + mono 16-bit PCM sine with
  /// smooth fades (abrupt edges are what make a tone sound harsh).
  @visibleForTesting
  static Uint8List buildChimeWav() {
    const totalSamples = sampleRate * durationMs ~/ 1000;
    const fadeIn = sampleRate * 30 ~/ 1000;
    const fadeOut = sampleRate * 90 ~/ 1000;
    final pcm = Int16List(totalSamples);
    for (var i = 0; i < totalSamples; i++) {
      final t = i / sampleRate;
      var envelope = 1.0;
      if (i < fadeIn) {
        envelope = i / fadeIn;
      } else if (i > totalSamples - fadeOut) {
        envelope = (totalSamples - i) / fadeOut;
      }
      final sample = math.sin(2 * math.pi * frequencyHz * t) * amplitude * envelope;
      pcm[i] = (sample * 32767).round().clamp(-32768, 32767);
    }

    final dataBytes = pcm.buffer.asUint8List();
    final out = BytesBuilder();
    void ascii(String s) => out.add(s.codeUnits);
    void u32(int v) => out.add(Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little));
    void u16(int v) => out.add(Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.little));

    ascii('RIFF');
    u32(36 + dataBytes.length);
    ascii('WAVE');
    ascii('fmt ');
    u32(16); // PCM chunk size
    u16(1); // PCM
    u16(1); // mono
    u32(sampleRate);
    u32(sampleRate * 2); // byte rate (mono, 16-bit)
    u16(2); // block align
    u16(16); // bits per sample
    ascii('data');
    u32(dataBytes.length);
    out.add(dataBytes);
    return out.toBytes();
  }
}
