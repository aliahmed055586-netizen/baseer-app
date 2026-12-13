import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/services/gemini_live.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/private_gateway.dart';
import '../../../../core/services/voice_ui_service.dart';
import '../../../../core/voice/global_voice_controller.dart';

/// A separate mode from camera narration. Do not claim the microphone while
/// merely displaying the consent prompt.
class LiveConversation extends StatefulWidget {
  const LiveConversation({super.key});
  @override
  State<LiveConversation> createState() => _LiveConversationState();
}

class _LiveConversationState extends State<LiveConversation>
    with WidgetsBindingObserver {
  final _voice = getIt<GlobalVoiceController>();
  GeminiLive? _session;
  String _status =
      'المحادثة صوتية فقط. لما تضغط ابدأ، صوتك هيتبعت لـ Google من غير صور. استخدم سماعة لو سمعت صدى.';
  bool _busy = false;
  bool _foreground = true;
  bool _owns = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_end('انتهت المحادثة لما التطبيق خرج للخلفية.'));
    }
  }

  Future<void> _begin() async {
    if (_busy || _session != null) return;
    final generation = ++_epoch;
    setState(() {
      _busy = true;
      _status = 'جاري الاتصال…';
    });
    try {
      final allowed = await getIt<PermissionService>().ensureMicrophone();
      if (!mounted || generation != _epoch) return;
      if (!allowed || !_foreground) {
        await _end('الميكروفون مش متاح.');
        return;
      }
      _owns = true;
      _voice.conversationActive = true;
      await Future.wait([_voice.stop(), getIt<VoiceUiService>().stop()]);
      if (!mounted || generation != _epoch) return;
      final session = GeminiLive(
        getIt<PrivateGateway>(),
        (status) {
          if (mounted && generation == _epoch)
            setState(() {
              _status = status;
              _busy = false;
            });
        },
        () {
          if (mounted && generation == _epoch)
            unawaited(_end('الاتصال انتهى أو الخدمة مش متاحة.'));
        },
      );
      _session = session;
      await session.start();
    } on Object {
      if (mounted && generation == _epoch) await _end('تعذر بدء المكالمة.');
    }
  }

  Future<void> _end(String status) async {
    final generation = ++_epoch;
    if (mounted)
      setState(() {
        _busy = true;
        _status = status;
      });
    await _session?.close();
    if (!mounted || generation != _epoch) return;
    setState(() {
      _session = null;
      _busy = false;
    });
    _restore();
  }

  void _restore() {
    if (!_owns) return;
    _owns = false;
    _voice.conversationActive = false;
    if (_foreground && _voice.enabled && _voice.onLiveVoice != null)
      unawaited(_voice.start());
  }

  @override
  void dispose() {
    ++_epoch;
    WidgetsBinding.instance.removeObserver(this);
    final session = _session;
    if (session != null) {
      unawaited(session.close().whenComplete(_restore));
    } else {
      _restore();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('محادثة بصير الصوتية'),
    content: Semantics(liveRegion: true, child: Text(_status)),
    actions: [
      if (_session == null && !_busy)
        FilledButton(onPressed: _begin, child: const Text('ابدأ المحادثة')),
      if (_session != null && !_busy)
        OutlinedButton(
          onPressed: _session!.silenceTurn,
          child: const Text('اسكت الرد الحالي'),
        ),
      FilledButton.tonal(
        onPressed: () => Navigator.pop(context),
        child: Text(_session != null || _busy ? 'إنهاء المكالمة' : 'إغلاق'),
      ),
    ],
  );
}
