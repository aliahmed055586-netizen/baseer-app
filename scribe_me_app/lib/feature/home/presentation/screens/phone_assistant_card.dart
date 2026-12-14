import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/voice/phone_assistant.dart';
import '../../../auth/presentation/cubit/session_cubit.dart';

class PhoneAssistantCard extends StatefulWidget {
  const PhoneAssistantCard(this.assistant, {super.key});
  final PhoneAssistant assistant;
  @override
  State<PhoneAssistantCard> createState() => _PhoneAssistantCardState();
}

class _PhoneAssistantCardState extends State<PhoneAssistantCard> {
  late final name = TextEditingController(text: getIt<PrefsService>().wakeName);
  bool whatsapp = false;
  bool busy = false;
  String note = '';
  @override
  void dispose() { name.dispose(); super.dispose(); }

  void message(String text) { if (mounted) setState(() => note = text); }
  Future<void> start() async {
    final assistant = widget.assistant;
    final wake = name.text.trim();
    if (!RegExp(r'^[ء-ي]{2,15}$').hasMatch(wake) || wake == 'يا') {
      message('اكتب اسم عربي من كلمة واحدة، من غير يا.');
      return;
    }
    if (!assistant.voice.enabled || assistant.voice.conversationActive) {
      message('فعّل الاستماع التلقائي من الإعدادات أو اضغط مطوّلًا على الميكروفون، واقفل المحادثة المباشرة الأول.');
      return;
    }
    setState(() { busy = true; note = ''; });
    try {
      final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
        scrollable: true, title: Text('تشغيل يا $wake؟'),
        content: Text('الميكروفون هيفضل شغّال خارج التطبيق لحد ١٠ دقايق والشاشة مفتوحة. خدمة التعرّف على الكلام على جهازك ممكن تستخدم الإنترنت. أي حد قريب منك ممكن ينادي المساعد. للإيقاف استخدم الإشعار أو قول يا $wake اقفل المساعد.'
          '${whatsapp ? '\n\nواتساب: هنبحث في جهات الاتصال على الجهاز. هتسمع اسم المستلم وآخر ٤ أرقام ونص الرسالة، وده بيتبعت لخدمة النطق لو الصوت السحابي شغّال. متستخدمش بيانات حساسة.\n\nخدمة إمكانية الوصول الاختيارية بتقدر تشوف محتوى نافذة واتساب وتضغط أزرار. Baseer بيستخدمها بعد تأكيدك بس لمطابقة المحادثة والنص والضغط على إرسال مرة واحدة. تقدر تقفلها من إعدادات أندرويد.' : ''}'),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialog,true), child: const Text('أوافق وأكمل'))],
      ));
      if (!mounted || ok != true) return;
      await getIt<PrefsService>().setWakeName(wake);
      if (whatsapp && await PhoneAssistant.channel.invokeMethod<bool>('enabled') != true) {
        message('لو حابب تستخدم الإرسال، فعّل Baseer • واتساب من إمكانية الوصول، وارجع اضغط بدء الجلسة.');
        await PhoneAssistant.channel.invokeMethod<bool>('settings');
        return;
      }
      if (!mounted) return;
      final permissions = getIt<PermissionService>();
      if (!await permissions.ensureNotifications() || !await permissions.ensureMicrophone() ||
          (whatsapp && !await Permission.contacts.request().isGranted)) {
        message('راجع أذونات الميكروفون والإشعارات، وجهات الاتصال لو اخترت واتساب.');
        return;
      }
      if (mounted && !await assistant.start(wake, whatsapp: whatsapp)) {
        message('تعذّر بدء الجلسة. راجع الإشعارات وخدمة التعرّف على الكلام.');
      }
    } on Object { message('مش قادر أشغّل المساعد على الجهاز ده دلوقتي.'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final assistant = widget.assistant;
    return BlocListener<SessionCubit, SessionState>(
      listener: (_, state) { if (!state.isAuthenticated) unawaited(assistant.stop()); },
      child: ListenableBuilder(listenable: assistant, builder: (context, _) => BaseerCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('مساعد التليفون', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          if (!assistant.value) ...[
            TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم النداء من غير «يا»', hintText: 'نور')),
            SwitchListTile.adaptive(contentPadding: EdgeInsets.zero, value: whatsapp,
              onChanged: busy ? null : (v) => setState(() => whatsapp = v),
              title: const Text('رسائل واتساب بتأكيد صوتي'), subtitle: const Text('واتساب العادي • محتاج جهات الاتصال وإمكانية الوصول')),
          ] else ...[
            Text('يا ${assistant.name}، اوصف الشاشة • محتاج تشغيل المشاركة من تحت.'),
            if (assistant.messages) Text('يا ${assistant.name}، ابعت واتساب لأحمد وقوله هتأخر. بعد المراجعة قول يا ${assistant.name}، أكّد الإرسال أو إلغاء.'),
          ],
          Semantics(liveRegion: true, child: Text(assistant.value ? assistant.status : note)),
          FilledButton.icon(onPressed: busy ? null : assistant.value ? assistant.stop : start,
            icon: Icon(assistant.value ? Icons.mic_off : Icons.mic),
            label: Text(assistant.value ? 'إيقاف المساعد' : 'بدء جلسة المساعد')),
        ]),
      )),
    );
  }
}
