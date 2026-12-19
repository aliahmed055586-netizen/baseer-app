import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../services/platform_bridge.dart';
import '../services/speech_service.dart';
import '../services/tts_service.dart';
import '../services/voice_intent.dart';
import 'global_voice_controller.dart';

typedef Recipient = ({String name, String phone});

/// Only a final, addressed utterance can enter this flow. Keep the actual
/// message verbatim; spelling normalization belongs to commands, not dictation.
class MessageCommand {
  static String? addressed(String input, String name) {
    final match = RegExp(r'^\s*يا\s*([^\s،,:]+)[\s،,:]+(.+)$').firstMatch(input);
    if (match == null || VoiceIntentParser.normalize(match[1]!) != VoiceIntentParser.normalize(name)) return null;
    return match[2]!.trim();
  }

  static ({String name, String body})? parse(String command) {
    final match = RegExp(r'^(?:[اأ]بعت|[اأ]رسل|ابعتلي)\s+(?:رسال[هة]\s+)?(?:علي?\s+|على\s+)?واتس\s*(?:ا|آ)?ب\s+لـ?\s*(.+)$').firstMatch(command);
    if (match == null) return null;
    final rest = match[1]!;
    final separator = RegExp(r'[\s،,]+(?:وقول(?:ه|ها|له|لها)|قوله|قولها|محتواها|نصها|وقل له|وقل لها)[\s،,:]+').firstMatch(rest);
    final who = (separator == null ? rest : rest.substring(0, separator.start)).trim();
    final body = separator == null ? '' : rest.substring(separator.end).trim();
    if (who.length < 2 || who.length > 60 || body.length > 400) return null;
    return (name: who, body: body);
  }

  static int? choice(String words) => switch (VoiceIntentParser.normalize(words)) {
    'الاول' || 'الاولي' || 'واحد' || '1' || '١' => 0,
    'التاني' || 'الثاني' || 'اتنين' || '2' || '٢' => 1,
    'التالت' || 'الثالث' || 'تلاته' || '3' || '٣' => 2,
    _ => null,
  };
}

class PhoneAssistant extends ValueNotifier<bool> {
  PhoneAssistant(this.voice, this.stt, this.tts, this.bridge, this.signedIn) : super(false) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'ended' && value) await stop();
    });
  }
  static const channel = MethodChannel('baseer/assistant');
  final GlobalVoiceController voice;
  final SpeechService stt;
  final TtsService tts;
  final PlatformBridge bridge;
  final bool Function() signedIn;
  bool background = false;
  String name = 'بصير';
  bool messages = false;
  bool _busy = false;
  bool _closed = false;
  int _epoch = 0;
  Timer? _expiry;
  List<Recipient> _matches = [];
  Recipient? _to;
  String _body = '';
  bool _reviewed = false;
  String status = '';
  bool get _pending => _matches.isNotEmpty || _to != null;
  bool _current(int epoch) => !_closed && value && epoch == _epoch && signedIn();

  Future<bool> start(String wake, {required bool whatsapp}) async {
    if (value || _closed || !signedIn() || background || !voice.enabled || voice.conversationActive) return false;
    final epoch = ++_epoch;
    if (!await bridge.startAudioRecordingService()) return false;
    if (_closed || !signedIn() || background || epoch != _epoch) {
      await bridge.stopAudioRecordingService();
      return false;
    }
    name = wake;
    messages = whatsapp;
    status = 'الجلسة شغّالة. ناديني يا $name.';
    voice.phoneInput = _listen;
    value = true;
    await voice.start();
    if (!_current(epoch) || !voice.started) {
      if (_current(epoch)) await stop();
      return false;
    }
    return true;
  }

  void _reset() {
    _expiry?.cancel();
    _matches = [];
    _to = null;
    _body = '';
    _reviewed = false;
  }

  void _report(String text) {
    if (_closed) return;
    status = text;
    notifyListeners();
  }

  Future<void> stop() async {
    ++_epoch;
    _reset();
    voice.phoneInput = null;
    if (_closed || !value) return;
    value = false;
    if (_busy) unawaited(tts.stop());
    _busy = false;
    if (background) unawaited(voice.stop());
    await bridge.stopAudioRecordingService();
  }

  // Never forward an unaddressed background utterance into the app's AI router.
  bool _listen(String raw, bool finalResult, bool guarded) {
    if (!value) return false;
    if (_busy || !signedIn()) return true;
    final command = MessageCommand.addressed(raw, name);
    if (command == null && !background && !_pending) return false;
    if (!finalResult || guarded) return true;
    if (command == null) {
      if (_pending && VoiceIntentParser.normalize(raw) == 'الغاء') _reset();
      return true;
    }
    final normalized = VoiceIntentParser.normalize(command);
    if (normalized == 'اقفل المساعد' || normalized == 'وقف المساعد') {
      unawaited(stop());
    } else if (_pending || MessageCommand.parse(command) != null || normalized.contains('واتس') ||
        normalized == 'اوصف الشاشه' || normalized == 'اقرا الشاشه') {
      unawaited(_turn(command));
    } else if (!background) {
      unawaited(voice.handleTranscript(command));
    }
    return true;
  }

  Future<void> _turn(String command) async {
    final epoch = _epoch;
    _busy = true;
    _expiry?.cancel();
    try {
      // Do not let read-back, a screen description, or a delayed partial
      // confirmation become input to the next turn.
      await stt.cancel();
      if (!_current(epoch)) return;
      final words = VoiceIntentParser.normalize(command);
      if (words == 'الغاء' || words == 'الغي' || words == 'بلاش') {
        _reset();
        await _say('لغيت الطلب.', epoch);
        return;
      }
      if (!_pending && (words == 'اوصف الشاشه' || words == 'اقرا الشاشه')) {
        if (await channel.invokeMethod<bool>('describe') != true) {
          await _say('شغّل مشاركة الشاشة من الرئيسية وافتح التطبيق التاني الأول.', epoch);
        }
        return;
      }
      if (!messages) {
        await _say('فعّل مساعدة واتساب من الرئيسية الأول.', epoch);
        return;
      }
      if (_reviewed) {
        final person = _to!;
        final text = _body;
        _reset(); // one use, even on errors, timeouts or an ambiguous response
        if (words != 'اكد الارسال') {
          await _say('لغيت الطلب. مفيش رسالة اتبعتت.', epoch);
          return;
        }
        if (!_current(epoch)) return;
        final clicked = await channel.invokeMethod<bool>('confirm', {
          'name': person.name, 'phone': person.phone, 'text': text,
        });
        await _say(clicked == true ? 'ضغطت إرسال في واتساب. مش قادر أتأكد من وصول الرسالة.' :
          'ما قدرتش أتأكد من المحادثة والنص. راجع واتساب قبل أي محاولة تانية.', epoch);
        return;
      }
      if (_matches.isNotEmpty) {
        final index = MessageCommand.choice(command);
        if (index == null || index >= _matches.length) {
          _reset();
          await _say('لغيت الطلب عشان الاسم مش مؤكد.', epoch);
          return;
        }
        _to = _matches[index];
        _matches = [];
      } else if (_to != null) {
        if (command.length > 400 || words == 'اكد الارسال') {
          _reset();
          await _say('لغيت الطلب. ابدأ من جديد برسالة قصيرة.', epoch);
          return;
        }
        _body = command;
      } else {
        final request = MessageCommand.parse(command);
        if (request == null) {
          await _say('قول ابعت واتساب، وبعدها اسم الشخص.', epoch);
          return;
        }
        if (await bridge.isScreenShareRunning()) {
          await bridge.stopScreenShareService();
          await _say('وقفت مشاركة الشاشة للخصوصية. اطلب الرسالة تاني.', epoch);
          return;
        }
        if (!_current(epoch)) return;
        final list = await channel.invokeListMethod<dynamic>('find', {'name': request.name});
        if (!_current(epoch)) return;
        if (list == null || list.isEmpty || list.length > 3) {
          await _say('محتاج اسم أدق ورقم محفوظ بكود الدولة. جرّب تاني.', epoch);
          return;
        }
        _body = request.body;
        _matches = [for (final item in list) (name: item['name'] as String, phone: item['phone'] as String)];
        if (_matches.length > 1) {
          final options = [for (final (i, p) in _matches.indexed) '${i+1}، ${_label(p)}'].join('. ');
          if (!await _say('$options. قول يا $name وبعدها رقم الاختيار.', epoch)) _reset();
          return;
        }
        _to = _matches.single;
        _matches = [];
      }
      if (_body.isEmpty) {
        if (!await _say('هتقول إيه لـ ${_label(_to!)}؟ قول يا $name وبعدها الرسالة.', epoch)) _reset();
      } else {
        final heard = await _say('واتساب إلى ${_label(_to!)}. نص الرسالة: $_body. للتأكيد قول يا $name، أكّد الإرسال. أو قول إلغاء.', epoch);
        if (heard && _current(epoch)) {
          _reviewed = true;
        } else { _reset(); }
      }
    } on Object {
      _reset();
      if (_current(epoch)) _report('تعذّر تنفيذ الطلب. راجع واتساب قبل إعادة المحاولة.');
    } finally {
      if (_current(epoch)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (_current(epoch)) {
          if (_pending) _expiry = Timer(const Duration(seconds: 30), _reset);
          _busy = false;
          if (voice.enabled && !voice.conversationActive) await stt.listen();
        }
      }
    }
  }

  String _label(Recipient person) => '${person.name}، آخر أرقام ${person.phone.substring(person.phone.length - 4).split('').join(' ')}';
  Future<bool> _say(String text, int epoch) async {
    if (!_current(epoch)) return false;
    _report(_pending ? 'في انتظار ردك. قول إلغاء لإلغاء الطلب.' : text);
    return tts.speakWhileCurrent(text, localeCode: 'ar', valid: () => _current(epoch));
  }

  @override
  void dispose() {
    unawaited(stop());
    _closed = true;
    channel.setMethodCallHandler(null);
    super.dispose();
  }
}
