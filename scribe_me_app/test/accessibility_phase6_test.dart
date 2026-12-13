import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:scribe_me_app/core/services/private_gateway.dart';
import 'package:scribe_me_app/core/services/vision_service.dart';
import 'dart:ui' show SemanticsAction;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scribe_me_app/core/storage/prefs_service.dart';
import 'package:scribe_me_app/core/theme/baseer_components.dart';
import 'package:scribe_me_app/core/theme/baseer_graphics.dart';
import 'package:scribe_me_app/core/widgets/accessible_control.dart';
import 'package:scribe_me_app/feature/live_assist/presentation/cubit/live_assist_cubit.dart';

class _Gateway extends PrivateGateway {
  @override
  bool supports(String name) => true;
  @override
  Future<Map<String, String>> headers() async => {};
}

void main() {
  test(
    'account quota denial does not upload a second copy of a frame',
    () async {
      final dio = Dio();
      var calls = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            calls++;
            handler.reject(
              DioException(
                requestOptions: request,
                response: Response<dynamic>(
                  requestOptions: request,
                  statusCode: 429,
                ),
              ),
            );
          },
        ),
      );
      final vision = VisionService(gateway: _Gateway(), dio: dio);
      final result = await vision.describe(
        Uint8List.fromList([1]),
        arabic: true,
        walking: true,
        prepared: true,
      );
      expect(result.source, VisionSource.unavailable);
      expect(calls, 1);
      await vision.dispose();
    },
  );
  test('Arabic by default and data saver persists across launches', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await PrefsService.create();
    expect(prefs.appLanguage, 'ar');
    expect(prefs.saveData, isFalse);
    await prefs.setSaveData(true);
    await prefs.setAppLanguage('en');
    final restored = await PrefsService.create();
    expect(restored.saveData, isTrue);
    expect(restored.appLanguage, 'en');
  });
  test('data saver does not slow walking alerts or object search', () {
    for (final save in [false, true]) {
      Duration interval(bool walking, bool search) =>
          LiveAssistCubit.samplingInterval(
            walking: walking,
            searching: search,
            saveData: save,
          );
      expect(interval(true, false).inMilliseconds, 900);
      expect(interval(false, true).inMilliseconds, 1500);
      expect(interval(false, false).inMilliseconds, save ? 4000 : 1500);
    }
  });
  testWidgets(
    'one actionable semantic node per control, including RTL at 200%',
    (tester) async {
      final semantics = tester.ensureSemantics();
      addTearDown(semantics.dispose);
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                textScaler: TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: SizedBox(
                  width: 300,
                  child: ListView(
                    children: [
                      BaseerPrimaryButton(
                        label: 'قراءة المستند',
                        icon: Icons.play_arrow,
                        onPressed: () => taps++,
                      ),
                      AccessibleControl(
                        label: 'تذكرني',
                        role: 'مربع اختيار',
                        toggled: false,
                        onTap: () => taps++,
                        child: const Text('تذكرني'),
                      ),
                      const BaseerViewfinderFrame(child: Text('جارٍ التحليل')),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (final label in ['قراءة المستند', 'تذكرني']) {
        final control = find.bySemanticsLabel(RegExp('^$label\$'));
        expect(control, findsOneWidget);
        final node = tester.getSemantics(control);
        expect(node.rect.height, greaterThanOrEqualTo(48));
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await tester.pump();
      }
      expect(taps, 2);
      expect(find.bySemanticsLabel('جارٍ التحليل'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
