import 'dart:async';

import '../services/app_logger.dart';
import '../services/voice_ui_service.dart';
import 'global_voice_controller.dart';
import 'voice_action.dart';
import 'voice_task.dart';

/// Performs a [VoiceAction] against the real app and confirms it out loud.
///
/// The executor owns the *wording* of every confirmation (so the spoken feedback
/// is consistent and testable) and delegates the *doing* to callbacks wired by the
/// shell. That split is what lets the whole action surface be unit-tested without
/// a router, a camera or a cubit.
class AiVoiceActionExecutor {
  AiVoiceActionExecutor({required VoiceUiService voice}) : _voice = voice;

  final VoiceUiService _voice;

  /// Navigate by screen name ('home' | 'live' | 'scan' | 'settings' | …).
  Future<void> Function(String screen)? onNavigateScreen;

  /// Turn Walking & Hazard Mode on/off (Live Assist owns the cubit).
  Future<void> Function(bool enabled)? onWalkingMode;

  /// Switch the runtime vision provider and persist it.
  Future<void> Function(String provider)? onSetProvider;

  /// Fire the native test pulse.
  Future<void> Function()? onTestVibration;

  /// Open the document/image picker.
  Future<void> Function({required bool image})? onPick;

  /// read | stop | nextPage | previousPage | goToPage.
  Future<void> Function(String control, int? page)? onDocumentControl;

  /// Summarise the loaded document with AI.
  Future<void> Function()? onSummarize;

  /// Answer a question about what the camera sees.
  Future<void> Function(String question)? onAskVision;

  /// Answer a general or document question.
  Future<void> Function(String question)? onAnswerQuestion;

  // ---- Phone control (wired to DeviceControlService by the shell) ----

  /// Open another app by spoken name/package. Returns the launched package
  /// label, or null when nothing matched / the service is off.
  Future<String?> Function(String appName)? onOpenApp;

  /// Tap the on-screen element matching the spoken target.
  Future<bool> Function(String target)? onClickElement;

  /// Type the user's dictated text into the focused field.
  Future<bool> Function(String text)? onTypeText;

  /// back | home | recents | notifications | lockScreen.
  Future<bool> Function(String action)? onDeviceGlobal;

  /// wifi | bluetooth | torch | volumeUp | volumeDown | airplane.
  /// Returns 'done' | 'opened_settings' | 'unsupported' | 'failed'.
  /// Returns a status word: 'done' | 'opened_settings' | 'unavailable'.
  Future<String> Function(String setting, bool enabled)? onDeviceSetting;

  /// Spoken lines for the latest notifications ([] when none / no access).
  Future<List<String>> Function()? onReadNotifications;

  /// Spoken lines describing the current (other-app) screen.
  Future<List<String>> Function()? onReadScreen;

  /// Runs a multi-step task through the confirmation-gated task runner.
  /// When unwired, the executor falls back to running steps one by one and
  /// stops before any send/call tap (never sends unconfirmed).
  Future<TaskRunResult> Function(VoiceTask task)? onRunTask;

  int _executed = 0;
  VoiceAction? _lastAction;

  int get executedCount => _executed;
  VoiceAction? get lastAction => _lastAction;

  /// Screen name → tab index, matching the shell.
  static const Map<String, int> screenTabs = {
    'home': 0,
    'scan': 1,
    'live': GlobalVoiceController.liveTabIndex,
    'profile': 3,
  };

  static const Map<String, String> screenNamesAr = {
    'home': 'الرئيسية',
    'scan': 'صور و اقرأ',
    'live': 'المساعد المباشر',
    'profile': 'حسابي',
    'history': 'الملفات المحفوظة',
    'settings': 'الإعدادات',
    'glasses': 'إعداد النظارة',
  };

  static const Map<String, String> providerNamesAr = {
    'auto': 'تلقائي',
    'gemini': 'Gemini',
    'nvidia': 'NVIDIA NIM',
    'groq': 'Groq',
    'onDevice': 'على الجهاز',
  };

  static const Map<String, String> settingNamesAr = {
    'wifi': 'الواي فاي',
    'bluetooth': 'البلوتوث',
    'torch': 'الكشاف',
    'airplane': 'وضع الطيران',
  };

  /// What to say after a phone action ran. Kept next to the executor so the
  /// wording (and its tests) live in one place.
  static const Map<String, String> globalNamesAr = {
    'back': 'رجعت خطوة لورا',
    'home': 'روحت الشاشة الرئيسية بتاعة التليفون',
    'recents': 'فتحت التطبيقات الأخيرة',
    'notifications': 'فتحت الإشعارات',
    'lockScreen': 'قفلت التليفون',
  };

  /// The honest answer when phone control cannot run: name the exact switch
  /// the user has to flip, because a blind user cannot hunt through Settings.
  static const String deviceControlUnavailableAr =
      'معرفتش أنفّذ ده، لأن خدمة التحكم في التليفون مش مفعّلة. '
      'افتح إعدادات بصير وفعل خدمة التحكم في التليفون الأول.';

  /// Runs [action]. Returns false when the action was a no-op (nothing is done
  /// and nothing is said, so the caller can decide what to answer instead).
  Future<bool> execute(VoiceAction action) async {
    if (action.isNoop) return false;
    _executed++;
    _lastAction = action;

    switch (action.type) {
      case VoiceActionType.navigate:
        final screen = action.screen!;
        await onNavigateScreen?.call(screen);
        await _voice.announce('تمام، فتحتلك ${screenNamesAr[screen] ?? screen}');
        return true;

      case VoiceActionType.toggleWalkingMode:
        final enabled = action.enabled ?? true;
        if (enabled) await onNavigateScreen?.call('live');
        await onWalkingMode?.call(enabled);
        // No confirmation here on purpose: the Live Assist cubit already speaks
        // "تم تفعيل وضع المشي والتنقل" and fires the chime + tactile double pulse,
        // and two sentences saying the same thing is worse than one.
        return true;

      case VoiceActionType.setVisionProvider:
        final provider = action.provider!;
        await onSetProvider?.call(provider);
        await _voice.announce(
          'ماشي، حولت المحرّك لـ ${providerNamesAr[provider] ?? provider}',
        );
        return true;

      case VoiceActionType.testVibration:
        await onTestVibration?.call();
        await _voice.announce('دي نبضة تجربة الاهتزاز، حسّها كويس');
        return true;

      case VoiceActionType.uploadPdf:
        await onPick?.call(image: false);
        return true;

      case VoiceActionType.uploadImage:
        await onPick?.call(image: true);
        return true;

      case VoiceActionType.documentControl:
        final control = action.control!;
        await onDocumentControl?.call(control, action.page);
        return true;

      case VoiceActionType.summarizeDocument:
        await onSummarize?.call();
        return true;

      case VoiceActionType.askVision:
        await onNavigateScreen?.call('live');
        await onAskVision?.call(action.question ?? '');
        return true;

      case VoiceActionType.answerQuestion:
        await onAnswerQuestion?.call(action.question ?? '');
        return true;

      case VoiceActionType.openApp:
        final app = action.appName!;
        final opened = await onOpenApp?.call(app);
        if (opened != null) {
          await _voice.announce('تمام، فتحتلك $app');
        } else {
          await _voice.announce(
            'معرفتش افتح $app. اتأكد إن اسم التطبيق صح، وإن خدمة التحكم في التليفون مفعّلة من إعدادات بصير.',
          );
        }
        return true;

      case VoiceActionType.clickElement:
        final target = action.target!;
        final clicked = await onClickElement?.call(target);
        await _voice.announce(
          clicked == true
              ? 'دست على $target'
              : 'ملقيتش $target على الشاشة دلوقتي. قول "إيه اللي على الشاشة" وأنا أقولك المتاح.',
        );
        return true;

      case VoiceActionType.typeText:
        final text = action.textToType!;
        final typed = await onTypeText?.call(text);
        await _voice.announce(
          typed == true
              ? 'كتبت: $text'
              : 'معرفتش اكتب، لأن مفيش خانة كتابة مركّزة دلوقتي، أو خدمة التحكم مش مفعّلة.',
        );
        return true;

      case VoiceActionType.deviceGlobal:
        final name = action.control!;
        final done = await onDeviceGlobal?.call(name);
        await _voice.announce(
          done == true
              ? 'تمام، ${globalNamesAr[name] ?? name}'
              : deviceControlUnavailableAr,
        );
        return true;

      case VoiceActionType.deviceSetting:
        final setting = action.settingName!;
        final enabled = action.enabled ?? true;
        final status = await onDeviceSetting?.call(setting, enabled);
        final label = settingNamesAr[setting] ?? setting;
        if (setting == 'volumeUp' || setting == 'volumeDown') {
          await _voice.announce(
            setting == 'volumeUp' ? 'عليت الصوت' : 'وطيت الصوت',
          );
        } else if (status == 'done') {
          await _voice.announce(
            enabled ? 'تمام، شغّلت $label' : 'تمام، طفيت $label',
          );
        } else if (status == 'opened_settings') {
          await _voice.announce(
            'فتحتلك إعدادات $label. شغّلها من هناك، الأندرويد بيمنع التطبيقات تبدلها لوحدها.',
          );
        } else {
          await _voice.announce('معرفتش أبدّل $label دلوقتي.');
        }
        return true;

      case VoiceActionType.readNotifications:
        final lines = await onReadNotifications?.call() ?? const [];
        if (lines.isEmpty) {
          await _voice.announce(
            'مفيش إشعارات جديدة، أو إذن قراءة الإشعارات مش مفعّل من إعدادات بصير.',
          );
        } else {
          await _voice.announce('إشعاراتك: ${lines.join('. ')}');
        }
        return true;

      case VoiceActionType.readScreen:
        final lines = await onReadScreen?.call() ?? const [];
        if (lines.isEmpty) {
          await _voice.announce(
            'الشاشة فاضية دلوقتي، أو خدمة التحكم في التليفون مش مفعّلة.',
          );
        } else {
          await _voice.announce('اللي على الشاشة: ${lines.join('، ')}');
        }
        return true;

      case VoiceActionType.doTask:
        final task = VoiceTask(steps: action.subActions);
        final runner = onRunTask;
        if (runner != null) {
          await runner(task);
          return true;
        }
        // Fallback without the gated runner: still never send unconfirmed.
        for (final step in action.subActions) {
          if (step.type == VoiceActionType.clickElement &&
              TaskVoiceParser.isSendOrCallTarget(step.target ?? '')) {
            await _voice.announce(
              'وقفت قبل الإرسال. قول دوس إرسال وقت ما تحب.',
            );
            break;
          }
          await execute(step);
        }
        return true;

      case VoiceActionType.none:
        return false;
    }
  }

  /// Confirms a control action that has nothing to say for itself (page turns).
  Future<void> announceControlDone(String text) => _voice.announce(text);

  /// Logs an action that had no handler wired, rather than pretending it ran.
  void reportUnwired(VoiceAction action) => AppLogger.instance.log(
        'voice',
        'no handler wired for ${action.type.name} — action not executed',
      );
}
