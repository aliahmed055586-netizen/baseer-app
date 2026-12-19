import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../../core/services/app_logger.dart';
import '../../../../core/services/azure_tts_player.dart';
import '../../../../core/services/egyptian_speech_config.dart';
import '../../../../core/services/voice_ui_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/accessible_control.dart';
import '../../../../core/widgets/app_widgets.dart';

/// Egyptian neural voice settings: male/female, pace, and clarity.
///
/// Every change applies immediately: the player restarts the current utterance
/// with the new voice, so the user hears the difference without leaving this
/// screen, and the choice is persisted for the next launch.
class EgyptianVoiceSettingsCard extends StatefulWidget {
  const EgyptianVoiceSettingsCard({super.key});

  @override
  State<EgyptianVoiceSettingsCard> createState() =>
      _EgyptianVoiceSettingsCardState();
}

class _EgyptianVoiceSettingsCardState extends State<EgyptianVoiceSettingsCard> {
  late EgyptianSpeechConfig _config;
  final _player = GetIt.instance<AzureTtsPlayer>();

  bool _previewing = false;
  String? _feedback;
  Future<void> _preview() async {
    if (_previewing || !_player.enabled) return;
    setState(() { _previewing = true; _feedback = null; });
    _player.retryPreview();
    final before = _player.completedChunks;
    try {
      await GetIt.instance<VoiceUiService>().announce(
        'إزيّك، أنا بَصير، تحبّ أقرالك إيه النهارده؟', force: true);
    } finally {
      if (mounted) {
        setState(() {
          _previewing = false;
          _feedback = _player.completedChunks > before
              ? 'سمعت الصوت المصري السحابي.'
              : _player.lastFailure ?? 'التجربة السحابية ما اكتملتش.';
        });
      }
    }
  }

  Future<void> _toggleCloud(bool enabled) async {
    if (_player.enabled == enabled) return;
    setState(() { _player.enabled = enabled; _feedback = null; });
    final voice = GetIt.instance<VoiceUiService>();
    await Future.wait([
      voice.stop(),
      GetIt.instance<PrefsService>().setCloudSpeech(enabled),
    ]);
    if (mounted && _player.enabled == enabled) {
      if (enabled) {
        await _preview();
      } else {
        await voice.announce('رجعنا لصوت الموبايل.', force: true);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    final prefs = GetIt.instance<PrefsService>();
    _config = EgyptianSpeechConfig(
      voice: EgyptianVoice.fromPref(prefs.egyptianVoice),
      pace: SpeechPace.fromPref(prefs.egyptianPace),
      prosody: ProsodyLevel.fromPref(prefs.egyptianProsody),
    );
  }

  /// Persists and applies [next], then speaks the confirmation it just changed.
  Future<void> _apply(EgyptianSpeechConfig next) async {
    setState(() => _config = next);
    final prefs = GetIt.instance<PrefsService>();
    await Future.wait([
      prefs.setEgyptianVoice(next.voice.prefValue),
      prefs.setEgyptianPace(next.pace.name),
      prefs.setEgyptianProsody(next.prosody.name),
      _player.applyConfig(next),
    ]);
    if (!mounted || _config != next || !_player.enabled) return;
    AppLogger.instance.log('settings', 'egyptian voice → $next');
    await _preview();
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('صوت المساعد', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppSpacing.xs),
          const Text('صوت التنقّل مسجّل جوّه التطبيق. صوت القراءة ووصف الصور بيتولّد حسب الكلام.'),
          Semantics(liveRegion: true, child: Text(
            !_player.enabled ? 'القراءة: صوت الجهاز' : _player.allowDeviceFallback
                ? 'القراءة: مصري مع بديل الجهاز' : 'القراءة: مصري فقط',
            style: Theme.of(context).textTheme.titleMedium)),
          if (!_player.hasProxy && _player.enabled)
            const Text('الخدمة مش متصلة. هنحاول نتصل عند التجربة.'),
          const SizedBox(height: 10),
          _OptionRow<bool>(
            title: 'مصدر صوت القراءة والوصف',
            options: const [false, true],
            selected: _player.enabled,
            labelOf: (cloud) => cloud ? 'الصوت السحابي' : 'صوت الجهاز',
            onSelected: _toggleCloud,
          ),
          const Text('صوت الجهاز بيتخطّى طلب توليد الصوت للسحابة. اختار صوت عربي محمّل على الجهاز لأقل تأخير. الصوت السحابي المصري بيبعت النص، بما فيه محتوى الملفات، عبر الإنترنت وبيستهلك من الباقة. التسجيلات الجاهزة وتنبيهات الخطر بتشتغل محليًا.'),
          if (!_player.enabled)
            OutlinedButton.icon(
              onPressed: () => GetIt.instance<VoiceUiService>().announce(
                'دي عيّنة من صوت الجهاز.', force: true),
              icon: const Icon(Icons.volume_up_rounded),
              label: const Text('جرّب صوت الجهاز'),
            ),
          if (_player.enabled) ...[
            AccessibleSwitchTile(
              title: 'السماح بصوت الجهاز كبديل',
              subtitle: 'مفعّل افتراضيًا عشان القراءة تكمّل لو السحابة اتأخرت. تقدر تقفله، باستثناء تنبيهات الخطر العاجلة.',
              value: _player.allowDeviceFallback,
              onChanged: (value) async {
                setState(() => _player.allowDeviceFallback = value);
                await GetIt.instance<PrefsService>().setDeviceFallback(value);
              },
            ),
            FilledButton.icon(
              onPressed: _previewing ? null : _preview,
              icon: const Icon(Icons.graphic_eq_rounded),
              label: Text(_previewing ? 'بنجرب الصوت…' : 'اسمع عيّنة بالمصري'),
            ),
            if (_feedback != null)
              Semantics(liveRegion: true, child: Text(_feedback!)),
            const SizedBox(height: 12),
            _OptionRow<EgyptianVoice>(
              title: 'نوع الصوت',
              options: EgyptianVoice.values,
              selected: _config.voice,
              labelOf: (v) => v.description,
              onSelected: (v) => _apply(_config.copyWith(voice: v)),
            ),
            const Divider(),
            _OptionRow<SpeechPace>(
              title: 'سرعة الكلام',
              options: SpeechPace.values,
              selected: _config.pace,
              labelOf: (v) => v.label,
              onSelected: (v) => _apply(_config.copyWith(pace: v)),
            ),
            const Divider(),
            AccessibleSwitchTile(
              title: 'وضوح النطق',
              subtitle: 'وقفات قصيرة عند النقاط مع صوت Azure',
              value: _config.prosody == ProsodyLevel.clear,
              onChanged: (on) => _apply(
                _config.copyWith(
                  prosody: on ? ProsodyLevel.clear : ProsodyLevel.natural,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A labelled row of exclusive choices, each announced when tapped.
class _OptionRow<T> extends StatelessWidget {
  const _OptionRow({
    required this.title,
    required this.options,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
  });

  final String title;
  final List<T> options;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.xs,
          children: [
            for (final option in options)
              ChoiceChip(
                label: Text(labelOf(option)),
                selected: option == selected,
                onSelected: (_) => onSelected(option),
              ),
          ],
        ),
      ],
    );
  }
}
