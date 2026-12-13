import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/services/chime_service.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/feature/live_assist/presentation/cubit/live_assist_cubit.dart';

/// Serves a canned Gemini reply and records the outgoing request.
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.reply);

  final String reply;
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    return ResponseBody.fromString(
      jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': reply},
              ],
            },
          },
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('Walking Mode proximity parsing', () {
    test('CLOSE / NEAR / NONE are recognised and the tag is stripped', () {
      final (close, closeText) =
          VisionService.parseProximity('[PROXIMITY: CLOSE] احترس، أمامك درج للأسفل');
      expect(close, ProximityLevel.close);
      expect(closeText, 'احترس، أمامك درج للأسفل');
      // The tag must never reach the voice: hearing "bracket proximity close"
      // before every warning would be worse than no tag at all.
      expect(closeText, isNot(contains('[PROXIMITY')));

      final (near, nearText) =
          VisionService.parseProximity('[PROXIMITY: NEAR] شخص على يسارك، مسافة قريبة');
      expect(near, ProximityLevel.near);
      expect(nearText, 'شخص على يسارك، مسافة قريبة');

      final (none, noneText) = VisionService.parseProximity('[PROXIMITY: NONE] الطريق آمن أمامك.');
      expect(none, ProximityLevel.none);
      expect(noneText, 'الطريق آمن أمامك.');
    });

    test('tolerates lower case, spacing and a tagless reply', () {
      expect(VisionService.parseProximity('[proximity: close] انتبه').$1,
          ProximityLevel.close);
      expect(VisionService.parseProximity('[ PROXIMITY :  near ] تنبيه').$1,
          ProximityLevel.near);
      // A model that ignores the tag must not be read as a hazard.
      final (level, text) = VisionService.parseProximity('طاولة أمامك مباشرة.');
      expect(level, ProximityLevel.none);
      expect(text, 'طاولة أمامك مباشرة.');
    });

    test('a bare tag leaves nothing to speak', () {
      final (level, text) = VisionService.parseProximity('[PROXIMITY: NONE]');
      expect(level, ProximityLevel.none);
      expect(text, isEmpty);
    });
  });

  group('Walking Mode prompt switching', () {
    test('walking requests use the mobility-safety prompt and return severity',
        () async {
      final adapter = _RecordingAdapter('[PROXIMITY: CLOSE] احترس، أمامك درج للأسفل');
      final dio = Dio()..httpClientAdapter = adapter;
      final service = VisionService(dio: dio, geminiKey: 'k');

      final result = await service.describe(
        Uint8List.fromList(const [1, 2, 3]),
        arabic: true,
        walking: true,
      );

      final body = adapter.last?.data as Map?;
      final prompt = (((body?['contents'] as List).first as Map)['parts'] as List).first as Map;
      expect(body?['generationConfig']['maxOutputTokens'], 96);
      final promptText = prompt['text'] as String;
      expect(promptText, contains('مرشد حركة وأمان'));
      expect(promptText, contains('[PROXIMITY: CLOSE]'));
      expect(promptText, contains('[PROXIMITY: NEAR]'));
      expect(promptText, contains('[PROXIMITY: NONE]'));

      expect(result.proximity, ProximityLevel.close);
      expect(result.text, 'احترس، أمامك درج للأسفل');
      expect(result.text, isNot(contains('PROXIMITY')));
    });

    test('walking requests never send the detailed description prompt', () async {
      final adapter = _RecordingAdapter('[PROXIMITY: NONE] الطريق آمن أمامك.');
      final dio = Dio()..httpClientAdapter = adapter;
      final service = VisionService(dio: dio, geminiKey: 'k');

      final result = await service.describe(Uint8List.fromList(const [1, 2, 3]), arabic: true, walking: true);
      expect(result.hasText, isFalse, reason: 'Do not announce that the path is safe');
      var prompt = ((((adapter.last?.data as Map)['contents'] as List).first as Map)['parts'] as List)
          .first as Map;
      expect(prompt['text'], isNot(contains('اقراه في نفس الجملة')));

      await service.describe(Uint8List.fromList(const [1, 2, 3]), arabic: true);
      prompt = ((((adapter.last?.data as Map)['contents'] as List).first as Map)['parts'] as List)
          .first as Map;
      expect(prompt['text'], contains('اقراه في نفس الجملة'));
      expect(prompt['text'], isNot(contains('مرشد حركة')));
    });
  });

  group('gentle proximity chime', () {
    test('is a valid mono 16-bit 22.05 kHz PCM WAV of ~220 ms', () {
      final wav = ChimeService.buildChimeWav();
      final bd = ByteData.sublistView(wav);
      String tag(int offset) => String.fromCharCodes(wav.sublist(offset, offset + 4));

      expect(tag(0), 'RIFF');
      expect(tag(8), 'WAVE');
      expect(tag(12), 'fmt ');
      expect(bd.getUint16(20, Endian.little), 1, reason: 'PCM');
      expect(bd.getUint16(22, Endian.little), 1, reason: 'mono');
      expect(bd.getUint32(24, Endian.little), ChimeService.sampleRate);
      expect(bd.getUint16(34, Endian.little), 16, reason: '16-bit');
      expect(tag(36), 'data');

      final dataLength = bd.getUint32(40, Endian.little);
      expect(wav.length, 44 + dataLength);
      final seconds = (dataLength ~/ 2) / ChimeService.sampleRate;
      expect(seconds, closeTo(ChimeService.durationMs / 1000, 0.02));
    });

    test('stays soft (never startling) and fades in and out', () {
      final wav = ChimeService.buildChimeWav();
      final bd = ByteData.sublistView(wav);
      var peak = 0;
      for (var i = 44; i + 2 <= wav.length; i += 2) {
        peak = math.max(peak, bd.getInt16(i, Endian.little).abs());
      }
      final relative = peak / 32767;
      expect(relative, lessThanOrEqualTo(0.35), reason: 'volume must stay gentle');
      expect(relative, greaterThan(0.20), reason: 'must still be clearly audible');

      // Abrupt edges are what make a tone sound harsh: both ends must be silent.
      expect(bd.getInt16(44, Endian.little).abs(), lessThan(300));
      expect(bd.getInt16(wav.length - 2, Endian.little).abs(), lessThan(300));
    });

    test('reports itself as not ready before init (no plugin needed to build)', () {
      expect(ChimeService().isReady, isFalse);
    });

    test('a broken audio backend degrades to silence instead of hanging the chain',
        () async {
      var attempts = 0;
      final chime = ChimeService(
        playerFactory: (_) {
          attempts++;
          throw StateError('missing audio plugin');
        },
      );

      await chime.init().timeout(const Duration(seconds: 2));
      expect(attempts, 1, reason: 'player creation was attempted');
      // The tone itself is pure Dart, so it exists even when playback cannot.
      expect(chime.isReady, isTrue);

      // Must complete at once rather than park the narration chain behind it.
      await expectLater(chime.play(times: 2), completes);
      await chime.dispose();
    });
  });

  group('proximity alert policy', () {
    test('chime count follows the severity: silent / one / two', () {
      expect(LiveAssistCubit.chimeCountFor(ProximityLevel.none), 0);
      expect(LiveAssistCubit.chimeCountFor(ProximityLevel.near), 1);
      expect(LiveAssistCubit.chimeCountFor(ProximityLevel.close), 2);
    });
  });
}
