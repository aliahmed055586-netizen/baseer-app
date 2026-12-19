import 'dart:async';

import '../services/app_logger.dart';
import '../services/voice_intent.dart';
import '../services/voice_ui_service.dart';
import 'device_voice_parser.dart';
import 'voice_action.dart';

/// A multi-step phone task: "افتح واتساب وابعت لأحمد رسالة أنا جاي" is three
/// actions, not one. [VoiceTaskRunner] executes them in order, announces each
/// step, stops at the first failure, and — critically — asks for spoken
/// confirmation before the step that actually *sends* (a send-button tap or a
/// call), because typing a message the user dictated is safe to do silently
/// while sending it is not.
class VoiceTask {
  const VoiceTask({required this.steps, this.transcript});

  final List<VoiceAction> steps;
  final String? transcript;
}

/// Outcome of a task run, so callers/tests can tell "finished" from
/// "stopped early on purpose" (before sending) and "failed at step N".
class TaskRunResult {
  const TaskRunResult({
    required this.completed,
    this.failedStepIndex,
    this.stoppedBeforeSend = false,
  });

  final bool completed;

  /// Index of the step that failed or was deliberately not run.
  final int? failedStepIndex;

  /// True when execution stopped at the confirmation gate before sending.
  final bool stoppedBeforeSend;
}

/// Splits one spoken sentence into a [VoiceTask] when it clearly contains
/// several phone actions. Pure and offline; anything it is unsure about
/// returns null and the single-action routing takes over.
class TaskVoiceParser {
  TaskVoiceParser._();

  static const Set<String> _sendWords = {'ارسال', 'ابعت', 'send'};

  /// "افتح واتساب وابعت لأحمد رسالة أنا جاي بعد عشر دقايق" →
  /// open WhatsApp, tap أحمد, type the message. The send tap itself is *not*
  /// added: the runner's confirmation gate owns that moment.
  static VoiceTask? parse(String transcript) {
    final segments = _segments(transcript);
    if (segments.isEmpty) return null;

    final steps = <VoiceAction>[];
    var sawSend = false;
    for (final segment in segments) {
      final sendSteps = _sendSegment(segment);
      if (sendSteps != null) {
        sawSend = true;
        steps.addAll(sendSteps);
        continue;
      }
      final action = DeviceVoiceParser.parse(segment);
      if (action != null) steps.add(action);
    }
    if (steps.isEmpty) return null;

    if (sawSend) {
      final normalizedName = VoiceIntentParser.normalize(
        steps
            .where((s) => s.type == VoiceActionType.openApp)
            .map((s) => s.appName ?? '')
            .join(' '),
      );
      if (!normalizedName.contains('واتس')) {
        steps.insert(
          0,
          const VoiceAction(
            type: VoiceActionType.openApp,
            appName: 'واتساب',
            reason: 'task_parser',
          ),
        );
      }
    }

    if (steps.length < 2) return null;
    return VoiceTask(steps: steps, transcript: transcript);
  }

  static List<String> _segments(String transcript) {
    final parts = transcript
        .split(
          RegExp(
            r'\s+(?:وبعدين|و بعدين|وبعدها|ثم)\s+'
            r'|\s+و(?=(?:افتح|ابعت|دوس|اضغط|اكتب|شغل|طفي|اقفل|ارجع|ولع)\s)',
          ),
        )
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    return parts;
  }

  /// Parses "ابعت لأحمد رسالة …" (optionally "ابعت لأحمد …") into the
  /// tap-chat + type steps. Returns null when there is no clear recipient
  /// and message — guessing either would send the wrong thing to the wrong
  /// person, which is the one failure this parser must never have.
  static List<VoiceAction>? _sendSegment(String segment) {
    final tokens = VoiceIntentParser.normalize(segment).split(' ');
    final idx = tokens.indexOf('ابعت');
    if (idx < 0) return null;
    var rest = tokens.sublist(idx + 1);

    // Drop a standalone "لـ/لي" token, or the leading لام attached to the name
    // ("لأحمد" normalises to "لاحمد" — the name is "احمد").
    if (rest.isNotEmpty && (rest.first == 'ل' || rest.first == 'لي')) {
      rest = rest.sublist(1);
    } else if (rest.isNotEmpty &&
        rest.first.length > 1 &&
        rest.first.startsWith('ل')) {
      rest = [rest.first.substring(1), ...rest.sublist(1)];
    }
    if (rest.isEmpty) return null;

    const markers = {'رساله', 'مسج', 'message', 'قوله', 'قولو', 'قولها', 'قولي'};
    final markerIndex = rest.indexWhere(markers.contains);

    final List<String> personTokens;
    final List<String> messageTokens;
    if (markerIndex >= 0) {
      personTokens = rest.sublist(0, markerIndex);
      messageTokens = rest.sublist(markerIndex + 1);
    } else if (rest.length >= 3) {
      // No marker word ("ابعت لأحمد أنا جاي"): a single-token name is the
      // only unambiguous reading; anything longer without a marker is left
      // to the AI router instead of guessed here.
      personTokens = rest.sublist(0, 1);
      messageTokens = rest.sublist(1);
    } else {
      return null;
    }
    if (personTokens.isEmpty || messageTokens.isEmpty) return null;

    return [
      VoiceAction(
        type: VoiceActionType.clickElement,
        target: personTokens.join(' '),
        reason: 'task_parser',
      ),
      VoiceAction(
        type: VoiceActionType.typeText,
        textToType: messageTokens.join(' '),
        reason: 'task_parser',
      ),
    ];
  }

  /// True when a click step would actually send/call, i.e. the step the
  /// confirmation gate exists for.
  static bool isSendOrCallTarget(String target) {
    final normalized = VoiceIntentParser.normalize(target);
    return _sendWords.any(normalized.contains) ||
        normalized.contains('اتصال') ||
        normalized.contains('call');
  }
}

/// Executes a [VoiceTask] step by step with spoken progress, a hard stop at
/// the first failure, and a confirmation gate before send/call taps.
///
/// All device work is delegated to callbacks (the shell wires them to
/// `DeviceControlService`), so the whole loop is unit-testable with fakes and
/// no phone. [confirm] is the spoken yes/no supplied by the global voice
/// controller; with no confirm handler, sends simply never happen.
class VoiceTaskRunner {
  VoiceTaskRunner({
    required VoiceUiService voice,
    this.onOpenApp,
    this.onClickElement,
    this.onTypeText,
    this.onDeviceGlobal,
    this.onDeviceSetting,
    this.confirm,
    this.isCancelled,
  }) : _voice = voice;

  final VoiceUiService _voice;

  Future<bool> Function(String app)? onOpenApp;
  Future<bool> Function(String target)? onClickElement;
  Future<bool> Function(String text)? onTypeText;
  Future<bool> Function(String action)? onDeviceGlobal;
  Future<String> Function(String setting, bool enabled)? onDeviceSetting;

  /// Asks a yes/no question aloud and resolves with the spoken answer.
  Future<bool> Function(String questionAr)? confirm;

  /// Polled between steps (the urgent-stop path flips this via the shell).
  bool Function()? isCancelled;

  VoiceTask? _lastTask;

  VoiceTask? get lastTask => _lastTask;

  static String _globalAr(VoiceAction step) => switch (step.control) {
        'back' => 'رجعت خطوة',
        'home' => 'روحت الشاشة الرئيسية',
        'recents' => 'فتحت التطبيقات الأخيرة',
        'notifications' => 'فتحت الإشعارات',
        'lockScreen' => 'قفلت التليفون',
        _ => 'تمام',
      };

  Future<TaskRunResult> run(VoiceTask task) async {
    _lastTask = task;
    AppLogger.instance.log('task', 'run ${task.steps.length} steps: ${task.steps}');

    for (var i = 0; i < task.steps.length; i++) {
      final step = task.steps[i];
      if (isCancelled?.call() ?? false) {
        await _voice.announce('وقفت المهمة.');
        return TaskRunResult(completed: false, failedStepIndex: i);
      }

      final ok = await _runStep(step, index: i);
      if (ok == null) {
        // Cancelled at the confirmation gate, before sending.
        return TaskRunResult(
          completed: false,
          failedStepIndex: i,
          stoppedBeforeSend: true,
        );
      }
      if (!ok) {
        await _voice.announce('وقفت هنا، معرفتش أكمل المهمة.');
        return TaskRunResult(completed: false, failedStepIndex: i);
      }
    }

    await _voice.announce('خلصت المهمة كلها.');
    return const TaskRunResult(completed: true);
  }

  /// Returns true/false for ran/failed, null when stopped at the gate.
  Future<bool?> _runStep(VoiceAction step, {required int index}) async {
    switch (step.type) {
      case VoiceActionType.openApp:
        final opened = await onOpenApp?.call(step.appName ?? '') ?? false;
        if (opened) await _voice.announce('فتحت ${step.appName}');
        return opened;

      case VoiceActionType.clickElement:
        final target = step.target ?? '';
        if (TaskVoiceParser.isSendOrCallTarget(target)) {
          final question = target.contains('اتصال') || target.contains('call')
              ? 'قبل ما أتصل، متأكد؟ قول أيوه أو لا.'
              : 'قبل ما أدوس $target و ابعت، متأكد؟ قول أيوه أو لا.';
          final agreed = await confirm?.call(question) ?? false;
          if (!agreed) {
            await _voice.announce(
              'تمام، وقفت قبل التنفيذ. قول دوس إرسال وقت ما تحب.',
            );
            return null;
          }
        }
        final clicked = await onClickElement?.call(target) ?? false;
        if (clicked) await _voice.announce('دست على $target');
        return clicked;

      case VoiceActionType.typeText:
        final typed = await onTypeText?.call(step.textToType ?? '') ?? false;
        if (typed) await _voice.announce('كتبت اللي قولته');
        return typed;

      case VoiceActionType.deviceGlobal:
        final done = await onDeviceGlobal?.call(step.control ?? '') ?? false;
        if (done) await _voice.announce(_globalAr(step));
        return done;

      case VoiceActionType.deviceSetting:
        final status =
            await onDeviceSetting?.call(step.settingName ?? '', step.enabled ?? true);
        if (status == 'done' || status == 'opened_settings') {
          await _voice.announce('تم تنفيذ خطوة ${step.settingName}');
          return true;
        }
        return false;

      default:
        await _voice.announce('خطوة مش مدعومة في المهام.');
        return false;
    }
  }
}
