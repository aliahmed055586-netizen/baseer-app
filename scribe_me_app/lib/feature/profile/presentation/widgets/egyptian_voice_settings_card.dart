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

  Future<void> _toggleCloud(bool enabled) async {
    setState(() => _player.enabled = enabled);
    final voice = GetIt.instance<VoiceUiService>();
    await Future.wait([
      voice.stop(),
      GetIt.instance<PrefsService>().setCloudSpeech(enabled),
    ]);
    if (mounted && _player.enabled == enabled) {
      await voice.announce(
        enabled
            ? 'هجرب الصوت المصري. لو الخدمة مش متاحة هستخدم صوت الموبايل.'
            : 'رجعنا لصوت الموبايل.',
        force: true,
      );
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
    // The confirmation is spoken with the new settings, so it doubles as a
    // preview: "شاكر، بطيء" is exactly what the user will hear from now on.
    await GetIt.instance<VoiceUiService>().announce(
      'تجربة ${next.voice.description}، ${next.pace.label}',
      force: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('صوت المساعد', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppSpacing.xs),
          if (!_player.hasProxy)
            const Text(
              'بصير بيستخدم صوت الموبايل. خدمة الصوت المصري السحابية مش متوصلة.',
            )
          else
            AccessibleSwitchTile(
              title: 'الصوت المصري السحابي',
              subtitle:
                  'بيبعت النص المنطوق، بما فيه محتوى الملفات، لخدمة الصوت. لو الاتصال فشل هنستخدم صوت الموبايل.',
              value: _player.enabled,
              onChanged: _toggleCloud,
            ),
          if (_player.hasProxy && _player.enabled) ...[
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
