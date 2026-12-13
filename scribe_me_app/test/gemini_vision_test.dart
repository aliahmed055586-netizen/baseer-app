import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/vision_service.dart';
import 'package:scribe_me_app/core/services/object_search.dart';

/// The Gemini provider is the primary path now, so its request shape and its
/// response parsing are pinned down without needing a device or a real key.
void main() {
  group('VisionService Gemini provider', () {
    test('location accepts only a region, never free model text', () async {
      var reply = 'RIGHT';
      RequestOptions? seen;
      final dio = Dio()..httpClientAdapter = _FakeAdapter((options) async {
        seen = options;
        return ResponseBody.fromString(jsonEncode({
          'candidates':[{'content':{'parts':[{'text':reply}]}}]
        }),200,headers:{Headers.contentTypeHeader:[Headers.jsonContentType]});
      });
      final service = VisionService(dio:dio,geminiKey:'test-only');
      Future<ImageRegion?> query() => service.locate(Uint8List.fromList([1,2]),'كرسي',
          prepared:true,cancelToken:CancelToken());
      expect(await query(),ImageRegion.right);
      expect(seen!.data.toString(),contains('كرسي'));
      reply = 'RIGHT. Walk to the right.';
      expect(await query(),isNull);
    });

    test('posts the frame inline with the Arabic prompt and speaks the reply', () async {
      RequestOptions? seen;
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter((options) async {
          seen = options;
          return ResponseBody.fromString(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'أمامك باب مفتوح وعلى يمينك كرسي.'},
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
        });
      final service = VisionService(
        dio: dio,
        apiKey: 'test-secondary-key',
        geminiKey: 'test-gemini-key',
        geminiModelName: 'gemini-flash-lite-latest',
      );

      expect(service.geminiConfigured, isTrue);
      final result = await service.describe(
        Uint8List.fromList(const [0xFF, 0xD8, 0xFF, 0xE0]),
        arabic: true,
      );

      expect(result.hasText, isTrue);
      expect(result.text, 'أمامك باب مفتوح وعلى يمينك كرسي.');
      expect(result.source, VisionSource.remote);

      // URL + auth header + model
      expect(seen?.uri.toString(),
          contains('models/gemini-flash-lite-latest:generateContent'));
      expect(seen?.headers['x-goog-api-key'], 'test-gemini-key');

      // Body: Arabic system prompt + inline JPEG payload
      final body = seen?.data as Map?;
      final contents = (body?['contents'] as List?)?.first as Map?;
      final parts = contents?['parts'] as List?;
      expect(parts, isNotNull);
      final prompt = (parts!.first as Map)['text'] as String;
      expect(prompt, contains('عين شخص كفيف مصري'));
      expect(prompt, contains('عائق أو شخص'));
      final inline = (parts[1] as Map)['inline_data'] as Map;
      expect(inline['mime_type'], 'image/jpeg');
      expect(inline['data'], isNotEmpty);
    });

    test('scene failover sends the frame to NVIDIA only after Gemini fails', () async {
      final hosts = <String>[];
      final dio = Dio()..httpClientAdapter = _FakeAdapter((request) async {
        hosts.add(request.uri.host);
        if (hosts.length == 1) return ResponseBody.fromString('{}', 503);
        return ResponseBody.fromString('{"choices":[{"message":{"content":"كرسي"}}]}', 200,
            headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
      });
      final service = VisionService(dio: dio, geminiKey: 'first', apiKey: 'second',
          baseUrl: 'https://vision.test/v1');
      final result = await service.describe(Uint8List.fromList([1, 2, 3]), arabic: true);
      expect(hosts, ['generativelanguage.googleapis.com', 'vision.test']);
      expect(result.text, 'كرسي');
    });

    test('the Arabic instruction is used even when the session language is not Arabic',
        () async {
      RequestOptions? seen;
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter((options) async {
          seen = options;
          return ResponseBody.fromString(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'يوجد باب مفتوح أمامك.'},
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
        });
      final service = VisionService(dio: dio, geminiKey: 'k');

      final result = await service.describe(
        Uint8List.fromList(const [1, 2, 3]),
        arabic: false,
      );

      expect(result.text, 'يوجد باب مفتوح أمامك.');
      // Gemini must be asked in Arabic regardless of the device/session locale —
      // an English-locale phone was the reported bug.
      final body = seen?.data as Map?;
      final parts = ((body?['contents'] as List).first as Map)['parts'] as List;
      final prompt = (parts.first as Map)['text'] as String;
      expect(prompt, contains('عين شخص كفيف مصري'));
      expect(prompt, contains('العامية المصرية'));
    });

    test('a Gemini failure degrades instead of throwing (session keeps running)',
        () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          (options) async => throw const _NetworkDown('no route to host'),
        );
      final service = VisionService(dio: dio, geminiKey: 'k');

      final result = await service.describe(
        Uint8List.fromList(const [7, 7, 7]),
        arabic: true,
      );

      expect(result.hasText, isFalse);
      expect(result.source, isNot(VisionSource.remote));
      expect(result.note, isNotNull);
    });

    test('an empty candidate list is treated as "nothing recognised"', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          (options) async => ResponseBody.fromString(
            jsonEncode({'candidates': []}),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          ),
        );
      final service = VisionService(dio: dio, geminiKey: 'k');

      final result = await service.describe(
        Uint8List.fromList(const [4, 4]),
        arabic: true,
      );
      expect(result.hasText, isFalse);
    });
  });
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._responder);

  final Future<ResponseBody> Function(RequestOptions options) _responder;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      _responder(options);

  @override
  void close({bool force = false}) {}
}

class _NetworkDown implements Exception {
  const _NetworkDown(this.message);
  final String message;
  @override
  String toString() => 'NetworkDown: $message';
}
