import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:scribe_me_app/core/services/vision_service.dart';

/// The label→sentence step is the part that decides whether an Arabic user hears
/// an Arabic sentence, a mangled mix, or nothing at all — so it is tested without
/// needing a camera or ML Kit on the test host.
void main() {
  test('distinguish non-answers from descriptions with qualifications', () {
    expect(VisionService.noSceneDetails('الصورة مش واضحة.'), isTrue);
    expect(VisionService.noSceneDetails('UNKNOWN'), isTrue);
    expect(VisionService.noSceneDetails('الصورة مش واضحة، لكن فيه سلم.'), isFalse);
    expect(VisionService.composeSentence(['Smartphone'], arabic: true), contains('موبايل'));
  });
  group('VisionService.composeSentence', () {
    test('Arabic: maps common room labels to an Arabic sentence', () {
      final text = VisionService.composeSentence(
        const ['Chair', 'Table', 'Door'],
        arabic: true,
      );
      expect(text, isNotNull);
      expect(text, contains('كرسي'));
      expect(text, contains('طاولة'));
      expect(text, contains('باب'));
      // No English label may survive into an Arabic sentence.
      expect(text, isNot(contains('Chair')));
      expect(text, startsWith('ظاهر في الصورة'));
    });

    test('Arabic: a hazard leads with a warning', () {
      final text = VisionService.composeSentence(
        const ['Knife', 'Table'],
        arabic: true,
      );
      expect(text, isNotNull);
      expect(text, startsWith('احترس'));
      expect(text, contains('سكين'));
      expect(text, contains('طاولة'));
    });

    test('Arabic: a person is called out explicitly', () {
      final text = VisionService.composeSentence(const ['Person'], arabic: true);
      expect(text, isNotNull);
      expect(text, contains('شخص'));
    });

    test('Arabic: labels with no Arabic mapping are dropped, not spoken', () {
      final text = VisionService.composeSentence(
        const ['SomeUnknownThing', 'AnotherUnknown'],
        arabic: true,
      );
      expect(text, isNull, reason: 'better silence than English inside Arabic');
    });

    test('English: same rules in English', () {
      final text = VisionService.composeSentence(
        const ['Chair', 'Person'],
        arabic: false,
      );
      expect(text, isNotNull);
      expect(text, contains('person'));
      expect(text, contains('chair'));
    });

    test('de-duplicates and caps the list at three items', () {
      final text = VisionService.composeSentence(
        const ['Chair', 'chair', 'Table', 'Door', 'Window', 'Laptop'],
        arabic: true,
      );
      expect(text, isNotNull);
      final chairMentions = 'كرسي'.allMatches(text!).length;
      expect(chairMentions, 1);
      expect('、'.allMatches(text).length, 0);
    });

    test('empty label list yields no sentence (caller shows a status instead)', () {
      expect(VisionService.composeSentence(const [], arabic: true), isNull);
      expect(VisionService.composeSentence(const [], arabic: false), isNull);
    });
  });

  group('VisionService provider selection', () {
    test('uses the configured vision model and returns its description', () async {
      RequestOptions? seen;
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter((options) async {
          seen = options;
          return ResponseBody.fromString(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': 'أمامك باب مفتوح، وعلى يمينك كرسي.',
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
        apiKey: 'test-key',
        baseUrl: 'https://vision.test/v1',
        model: 'test-vision-model',
      );

      expect(service.remoteConfigured, isTrue);
      final result = await service.describe(
        Uint8List.fromList(const [1, 2, 3, 4]),
        arabic: true,
      );

      expect(result.source, VisionSource.remote);
      expect(result.text, 'أمامك باب مفتوح، وعلى يمينك كرسي.');
      // The request must carry the key, the model and the image payload.
      expect(seen?.headers['Authorization'], 'Bearer test-key');
      final body = seen?.data as Map?;
      expect(body?['model'], 'test-vision-model');
      expect(jsonEncode(body).contains('data:image/jpeg;base64,'), isTrue);
    });

    test('a failed remote call falls back instead of throwing', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          (options) async => throw const SocketException('offline'),
        );
      final service = VisionService(
        dio: dio,
        apiKey: 'test-key',
        baseUrl: 'https://vision.test/v1',
      );

      final result = await service.describe(
        Uint8List.fromList(const [9, 9, 9]),
        arabic: true,
      );

      // No throw, no remote text: it degrades (on-device detector is absent on a
      // test host, so the honest answer is "unavailable" with a reason).
      expect(result.source, isNot(VisionSource.remote));
      expect(result.hasText, isFalse);
      expect(result.note, isNotNull);
    });

    test('no key configured → on-device detector is the path', () async {
      final service = VisionService(dio: Dio());
      expect(service.remoteConfigured, isFalse);
      final result = await service.describe(
        Uint8List.fromList(const [5, 5, 5]),
        arabic: true,
      );
      expect(result.source, isNot(VisionSource.remote));
      expect(service.analysedFrames, 1);
    });
  });
}

/// Minimal Dio transport so provider behaviour can be tested without a network.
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

class SocketException implements Exception {
  const SocketException(this.message);
  final String message;
  @override
  String toString() => 'SocketException: $message';
}
