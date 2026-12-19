import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/screen_description.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../core/services/vision_service.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../auth/presentation/cubit/session_cubit.dart';

class ScreenDescriptionCard extends StatefulWidget {
  const ScreenDescriptionCard({super.key});
  @override
  State<ScreenDescriptionCard> createState() => _ScreenDescriptionCardState();
}

class _ScreenDescriptionCardState extends State<ScreenDescriptionCard> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  late final ScreenDescription session;
  bool configuring = false;
  @override
  void initState() {
    super.initState();
    final account = context.read<SessionCubit>();
    session = ScreenDescription(getIt<VisionService>(), getIt<TtsService>(),
        () => mounted && account.state.isAuthenticated);
  }
  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }

  Future<void> configure() async {
    if (configuring) return;
    configuring = true;
    try {
      final choice = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('وصف شاشة التليفون'),
        content: const Text('لمدة ١٠ دقايق بحد أقصى، أندرويد هيشارك الشاشة مع Baseer. لقطات من التطبيقات التانية هتتبعت لخدمة الرؤية، والوصف لخدمة الصوت لو مفعّلة، وده بيستهلك من باقتك.\n\nاللقطات ممكن تشمل رسائل وإشعارات وبيانات خاصة. اختار تطبيق واحد لو متاح، وما تفتحش كلمات سر أو بيانات دفع.\n\nعند الطلب: اضغط «اوصف دلوقتي» من الإشعار واقفله خلال ٣ ثواني. التلقائي: بنفحص التغييرات كل ٦ ثواني تقريبًا. تقدر توقف المشاركة من الإشعار في أي وقت.'),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('أوافق • عند الطلب')),
          OutlinedButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('أوافق • تلقائي عند التغيير')),
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('إلغاء')),
        ],
      ));
      if (choice == null || !mounted) return;
      if (!session.vision.hasSceneProvider) await session.vision.gateway?.reconnect();
      if (!mounted) return;
      if (!session.vision.hasSceneProvider) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('محتاج خدمة رؤية سحابية متصلة. راجع إعدادات الرؤية.')));
        return;
      }
      final granted = await getIt<PermissionService>().ensureNotifications();
      if (!mounted) return;
      if (!granted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('فعّل الإشعارات عشان تقدر توصف وتوقف المشاركة.')));
        return;
      }
      await session.request(automatic: choice);
    } finally { configuring = false; }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return BlocListener<SessionCubit, SessionState>(
    listener: (_, account) {
      if (!account.isAuthenticated && session.value != ScreenSession.off) unawaited(session.stop());
    },
    child: ValueListenableBuilder<ScreenSession>(valueListenable: session, builder: (context, state, _) {
      final active = state != ScreenSession.off;
      return BaseerCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('وصف شاشة التليفون', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Semantics(liveRegion: true, child: Text(switch (state) {
          ScreenSession.off => session.failed ? 'تعذّر وصف الشاشة. راجع الاتصال وإذن الإشعارات.' : 'اسمع وصف التطبيقات التانية عند الطلب أو تلقائيًا.',
          ScreenSession.requesting => 'اختار اللي عايز تشاركه مع أندرويد.',
          ScreenSession.manual => 'افتح التطبيق التاني واضغط «اوصف دلوقتي» من إشعار Baseer. اقفل الإشعارات خلال ٣ ثواني.',
          ScreenSession.automatic => 'افتح التطبيق التاني. الوصف التلقائي شغّال. للإيقاف استخدم إشعار Baseer.',
        })),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(onPressed: active ? session.stop : configure,
          icon: Icon(active ? Icons.stop_screen_share : Icons.screen_share_outlined),
          label: Text(active ? 'إيقاف مشاركة الشاشة' : 'اختار طريقة الوصف')),
      ]));
    }),
  );
  }
}
