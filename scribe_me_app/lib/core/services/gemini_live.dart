import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show Endian;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'private_gateway.dart';
import 'app_logger.dart';

/// One explicit, audio-only conversation. No saved audio, automatic reconnect,
/// camera access, or tools. Only single-use tokens leave the gateway.
class GeminiLive {
  GeminiLive(this.gateway, this.onStatus, this.onEnded);
  final PrivateGateway gateway;
  final void Function(String) onStatus;
  final void Function() onEnded;
  static const _pcm = MethodChannel('baseer/live_pcm');
  final _dio = Dio();
  final _recorder = AudioRecorder();
  final _clock = Stopwatch();
  WebSocket? _socket;
  StreamSubscription<Uint8List>? _mic;
  Timer? _timeout;
  Future<void>? _closing;
  bool _ready = false;
  bool _replying = false;
  bool _discardTurn = false;
  int? _lastLoudMs;

  // Approximate speech end from the input level; this is not acoustic latency.
  void _observeLevel(Uint8List bytes) {
    final pcm = ByteData.sublistView(bytes);
    var loud = 0;
    for (int i = 0; i + 1 < bytes.length; i += 16) {
      if (pcm.getInt16(i, Endian.little).abs() > 1200 && ++loud >= 4) {
        _lastLoudMs = _clock.elapsedMilliseconds;
        break;
      }
    }
  }

  int _queuedBytes = 0;
  bool get closed => _closing != null;

  Future<void> start() async {
    _clock.start();
    _timeout = Timer(const Duration(seconds: 20), _failed);
    try {
      if (!gateway.supports('gemini')) throw StateError('No gateway');
      final response = await _dio.post<Map<String, dynamic>>(
        '${PrivateGateway.root}/live',
        data: <String, dynamic>{},
        options: Options(headers: await gateway.headers(), followRedirects: false),
      );
      if (closed) return;
      final name = response.data?['name'] as String;
      if (!name.startsWith('auth_tokens/')) throw const FormatException();
      final uri = Uri(
        scheme: 'wss',
        host: 'generativelanguage.googleapis.com',
        path:
            '/ws/google.ai.generativelanguage.v1alpha.GenerativeService.BidiGenerateContentConstrained',
        queryParameters: {'access_token': name},
      );
      final socket = await WebSocket.connect(uri.toString());
      if (closed) {
        unawaited(socket.close());
        return;
      }
      _socket = socket;
      socket.listen(
        _receive,
        onDone: _failed,
        onError: (Object _) => _failed(),
      );
      socket.add(jsonEncode({'setup': response.data!['setup']}));
    } on Object {
      _failed();
    }
  }

  void _receive(dynamic raw) {
    if (closed) return;
    try {
      final message =
          jsonDecode(raw is String ? raw : utf8.decode(raw as List<int>))
              as Map;
      if (message.containsKey('error') || message.containsKey('goAway')) {
        _failed();
        return;
      }
      if (message.containsKey('setupComplete') && !_ready) {
        _ready = true;
        unawaited(_listen());
      }
      final content = message['serverContent'] as Map?;
      if (content == null) return;
      if (content['turnComplete'] == true || content['interrupted'] == true) {
        _replying = false;
        _discardTurn = false;
      }
      if (content['interrupted'] == true) {
        unawaited(interrupt());
        return;
      }
      if (_discardTurn) return;
      for (final part
          in (content['modelTurn']?['parts'] as List? ?? const [])) {
        final data = part['inlineData'];
        if (data == null || part['thought'] == true) continue;
        if (data['mimeType'] != 'audio/pcm;rate=24000')
          throw const FormatException();
        final bytes = base64Decode(data['data'] as String);
        if (_queuedBytes + bytes.length > 480000)
          throw StateError('Playback lag');
        if (!_replying) {
          final last = _lastLoudMs;
          if (last != null)
            AppLogger.instance.log(
              'live-audio',
              'last loud input to first PCM: ${_clock.elapsedMilliseconds - last} ms',
            );
          _lastLoudMs = null;
          _replying = true;
        }
        _queuedBytes += bytes.length;
        unawaited(_write(bytes));
      }
    } on Object {
      _failed();
    }
  }

  Future<void> _listen() async {
    try {
      final input = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          echoCancel: true,
          noiseSuppress: true,
        ),
      );
      if (closed) {
        await _recorder.stop();
        return;
      }
      _timeout?.cancel();
      _timeout = Timer(const Duration(minutes: 9), _failed);
      onStatus(
        'الميكروفون مفتوح. اتكلم مع بصير. الاتصال استغرق ${_clock.elapsedMilliseconds} مللي ثانية.',
      );
      _mic = input.listen(
        (bytes) {
          if (closed) return;
          if (!gateway.connected || _socket?.readyState != WebSocket.open) {
            _failed();
            return;
          }
          _observeLevel(bytes);
          _socket!.add(
            jsonEncode({
              'realtimeInput': {
                'audio': {
                  'mimeType': 'audio/pcm;rate=16000',
                  'data': base64Encode(bytes),
                },
              },
            }),
          );
        },
        onError: (Object _) => _failed(),
        onDone: _failed,
      );
    } on Object {
      _failed();
    }
  }

  Future<void> _write(Uint8List bytes) async {
    try {
      await _pcm.invokeMethod<void>('write', bytes);
    } on Object {
      _failed();
    } finally {
      _queuedBytes -= bytes.length;
    }
  }

  void silenceTurn() {
    if (_replying) _discardTurn = true;
    unawaited(interrupt());
  }

  Future<void> interrupt() async {
    final start = _clock.elapsedMilliseconds;
    try {
      await _pcm.invokeMethod<void>('clear');
      if (!closed)
        AppLogger.instance.log(
          'live-audio',
          'clear request to PCM flush: ${_clock.elapsedMilliseconds - start} ms',
        );
    } on Object {
      _failed();
    }
  }

  void _failed() {
    if (!closed) {
      unawaited(close());
      onEnded();
    }
  }

  Future<void> close() => _closing ??= Future.microtask(_release);
  Future<void> _release() async {
    _timeout?.cancel();
    _dio.close(force: true);
    unawaited(interrupt());
    unawaited(_socket?.close());
    try {
      await _mic?.cancel();
    } on Object {}
    try {
      await _recorder.stop();
    } on Object {}
    try {
      await _recorder.dispose();
    } on Object {}
  }
}
