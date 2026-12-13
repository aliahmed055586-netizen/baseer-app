import 'dart:async';

import '../services/app_logger.dart';
import '../services/voice_ui_service.dart';
import 'global_voice_controller.dart';
import 'voice_action.dart';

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
    'onDevice': 'على الجهاز',
  };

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
