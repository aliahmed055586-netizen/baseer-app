import 'dart:async';
import 'package:flutter/material.dart';
import '../di/injector.dart';
import '../services/tts_service.dart';

/// Standalone demonstration: no session, permissions, camera or cloud needed.
class RoomDemoButton extends StatelessWidget {
  const RoomDemoButton({super.key});

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.headphones_rounded),
    label: const Text('جرّب الوصف الصوتي بدون إنترنت'),
    onPressed: () async {
      await getIt<TtsService>().stop();
      if (context.mounted) {
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => const _RoomDemo(),
        ));
      }
    },
  );
}

class _RoomDemo extends StatefulWidget {
  const _RoomDemo();
  @override
  State<_RoomDemo> createState() => _RoomDemoState();
}

class _RoomDemoState extends State<_RoomDemo> with WidgetsBindingObserver {
  static const spots = [
    ('قدامك كرسي.', .50, .62),
    ('على يمينك باب.', .88, .45),
    ('على شمالك موبايل.', .17, .84),
  ];
  final _audio = getIt<TtsService>();
  int _turn = 0;
  int? _selected;
  bool _playing = false;
  String _status = 'اختار رقم من الصورة أو من القائمة.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> _select(int index) async {
    final turn = ++_turn;
    final line = spots[index].$1;
    final stop = _playing && _selected == index;
    setState(() {
      _selected = index;
      _playing = !stop;
      _status = line;
    });
    try {
      if (stop) {
        await _audio.stop();
        return;
      }
      final played = await _audio.playExample(line, () => mounted && turn == _turn);
      if (!played && mounted && turn == _turn) {
        setState(() => _status = 'التسجيل اتوقف. اضغط للمحاولة تاني.');
      }
    } on Object {
      if (mounted && turn == _turn) {
        unawaited(_audio.stop());
        setState(() => _status = 'تعذّر تشغيل التسجيل. اضغط للمحاولة تاني.');
      }
    } finally {
      if (mounted && turn == _turn) setState(() => _playing = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    ++_turn;
    if (_playing) unawaited(_audio.stop());
    if (mounted) setState(() => _playing = false);
  }

  @override
  void dispose() {
    ++_turn;
    WidgetsBinding.instance.removeObserver(this);
    if (_playing) unawaited(_audio.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('Baseer • تجربة صوتية')),
      body: SafeArea(child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660),
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Text('فين الحاجة؟', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Text('محاكاة بصورة ثابتة ومواقع محددة مسبقًا. بنشغّل تسجيلات التطبيق الحقيقية، مش تحليل مباشر بالكاميرا.'),
          const SizedBox(height: 16),
          ClipRRect(borderRadius: BorderRadius.circular(24), child: AspectRatio(
            aspectRatio: 1200 / 896,
            child: LayoutBuilder(builder: (_, size) => Stack(fit: StackFit.expand, children: [
              Image.asset('assets/images/demo_room.jpg', fit: BoxFit.cover,
                semanticLabel: 'غرفة فيها كرسي وباب وموبايل على ترابيزة'),
              for (var i = 0; i < spots.length; i++)
                Positioned(left: (size.maxWidth - 48) * spots[i].$2,
                  top: (size.maxHeight - 48) * spots[i].$3,
                  child: ExcludeSemantics(child: Material(
                    color: _selected == i ? const Color(0xff75edbc) : const Color(0xff231936),
                    shape: const CircleBorder(side: BorderSide(color: Colors.white, width: 2)),
                    child: InkWell(customBorder: const CircleBorder(), onTap: () => _select(i),
                      child: SizedBox.square(dimension: 48, child: Center(child: Text('${i + 1}',
                        style: TextStyle(color: _selected == i ? Colors.black : Colors.white,
                          fontWeight: FontWeight.bold, fontSize: 19))))),
                  ))),
            ])),
          )),
          Padding(padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(_status, style: Theme.of(context).textTheme.titleLarge)),
          for (var i = 0; i < spots.length; i++)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(minimumSize: const Size(48, 56)),
              onPressed: () => _select(i),
              icon: Icon(_playing && _selected == i ? Icons.stop_rounded : Icons.volume_up_rounded),
              label: Text('${i + 1} • ${spots[i].$1}'),
            )),
        ]),
      ))),
    ),
  );
}
