import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scribe_me_app/app.dart';
import 'package:scribe_me_app/core/di/injector.dart';
import 'package:scribe_me_app/core/storage/prefs_service.dart';
import 'package:scribe_me_app/core/storage/hive_service.dart';
import 'package:scribe_me_app/core/storage/secure_storage_service.dart';
void main(){
 testWidgets('capture empty-state interfaces', (t) async {
  t.view.devicePixelRatio=1; t.view.physicalSize=const Size(408,894);
  final key=GlobalKey();
  await t.runAsync(()async{
    SharedPreferences.setMockInitialValues({});
    final prefs=await PrefsService.create(); await prefs.setAppLanguage('ar');await prefs.setGlobalVoice(false);await prefs.setVoiceUiGuidance(false);await prefs.setCloudSpeech(false);await prefs.markHomeOnboarding();await prefs.markSnapOnboarding();await prefs.markLiveAssistOnboarding();
    final hive=HiveService(); await hive.init(path:Directory.systemTemp.createTempSync().path);
    await Injector.init(prefs:prefs,hive:hive,secure:SecureStorageService());
    await EasyLocalization.ensureInitialized();
    for(final e in {'Cairo':'assets/fonts/cairo/Cairo-Variable.ttf','MaterialIcons':'fonts/MaterialIcons-Regular.otf'}.entries){await (FontLoader(e.key)..addFont(rootBundle.load(e.value))).load();}
  });
  await t.pumpWidget(RepaintBoundary(key:key,child:EasyLocalization(supportedLocales:const [Locale('en'),Locale('ar')],path:'assets/translations',startLocale:const Locale('ar'),saveLocale:false,useOnlyLangCode:true,child:const BaseerApp())));
  Future<void> shot(String id) async {
    for(int i=0;i<7;i++){await t.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:90)));await t.pump(const Duration(milliseconds:300));}
    await t.runAsync(()async{final img=await (key.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage(pixelRatio:2);File('/tmp/$id.png').writeAsBytesSync((await img.toByteData(format:ui.ImageByteFormat.png))!.buffer.asUint8List());});
  }
  await shot('home');
  final bar=t.widget<NavigationBar>(find.byType(NavigationBar));
  bar.onDestinationSelected!(1); await shot('scan');
  bar.onDestinationSelected!(2); await shot('live');
  bar.onDestinationSelected!(0); await t.pump();
  await t.drag(find.byType(ListView).first,const Offset(0,-660));await shot('assistant');
  Navigator.of(t.element(find.byType(NavigationBar))).pushNamed('/login');await shot('login');
  await t.tap(find.text('جرّب الوصف الصوتي بدون إنترنت').last);await shot('room');
  await t.pumpWidget(const SizedBox.shrink());
 });
}
