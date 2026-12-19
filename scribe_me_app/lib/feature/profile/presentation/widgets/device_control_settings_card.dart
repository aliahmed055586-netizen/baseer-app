import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/device_control_service.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/services/voice_ui_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/accessible_control.dart';
import '../../../../core/widgets/app_widgets.dart';

/// "التحكم في التليفون والفتح بالصوت" — the switches and system-permission
/// shortcuts for everything in the phone-control layer.
///
/// Every toggle confirms itself out loud (a blind user cannot see whether a
/// switch took), and every failure names the exact permission to grant
/// instead of failing silently. Status subtitles re-query the platform on
/// each build, so returning from a system settings screen shows fresh state.
class DeviceControlSettingsCard extends StatefulWidget {
  const DeviceControlSettingsCard({super.key});

  @override
  State<DeviceControlSettingsCard> createState() =>
      _DeviceControlSettingsCardState();
}

class _DeviceControlSettingsCardState extends State<DeviceControlSettingsCard> {
  final _device = getIt<DeviceControlService>();
  final _prefs = getIt<PrefsService>();
  final _voice = getIt<VoiceUiService>();

  late bool _wakeWord;
  late bool _bubble;

  @override
  void initState() {
    super.initState();
    _wakeWord = _prefs.wakeWordEnabled;
    _bubble = _prefs.overlayBubbleEnabled;
  }

  Future<void> _setWakeWord(bool value) async {
    if (value) {
      final granted = await getIt<PermissionService>().ensureMicrophone();
      if (!granted) {
        await _voice.announce(
          'محتج إذن الميكروفون الأول عشان أقدر أسمع كلمة يا بصير.',
          force: true,
        );
        return;
      }
      final started = await _device.startWakeWord();
      if (!started) {
        await _voice.announce(
          'معرفتش أشغّل الاستماع الدائم دلوقتي. جرّب تاني من هنا.',
          force: true,
        );
        return;
      }
      await _prefs.setWakeWordEnabled(true);
      if (mounted) setState(() => _wakeWord = true);
      await _voice.announce(
        'تم تفعيل كلمة التنبيه. قول يا بصير في أي وقت، والشاشة مقفولة، هنفتحلك الوصف المباشر.',
        force: true,
      );
    } else {
      await _device.stopWakeWord();
      await _prefs.setWakeWordEnabled(false);
      if (mounted) setState(() => _wakeWord = false);
      await _voice.announce('تم إيقاف الاستماع الدائم لكلمة يا بصير.', force: true);
    }
  }

  Future<void> _setBubble(bool value) async {
    if (value) {
      if (!await _device.canDrawOverlays()) {
        await _device.openOverlaySettings();
        await _voice.announce(
          'فعّل إذن الظهور فوق التطبيقات من الإعدادات، وبعدين ارجع شغّل الفقاعة من هنا.',
          force: true,
        );
        return;
      }
      final started = await _device.startOverlay();
      if (!started) {
        await _voice.announce('معرفتش أشغّل الفقاعة دلوقتي.', force: true);
        return;
      }
      await _prefs.setOverlayBubbleEnabled(true);
      if (mounted) setState(() => _bubble = true);
      await _voice.announce(
        'تم تفعيل فقاعة بصير. هتلاقيها فوق أي تطبيق، المسها في أي وقت.',
        force: true,
      );
    } else {
      await _device.stopOverlay();
      await _prefs.setOverlayBubbleEnabled(false);
      if (mounted) setState(() => _bubble = false);
      await _voice.announce('تم إيقاف الفقاعة العائمة.', force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AccessibleSwitchTile(
            title: 'wake_word'.tr(),
            subtitle: 'wake_word_desc'.tr(),
            value: _wakeWord,
            onChanged: _setWakeWord,
          ),
          const Divider(),
          AccessibleSwitchTile(
            title: 'overlay_bubble'.tr(),
            subtitle: 'overlay_bubble_desc'.tr(),
            value: _bubble,
            onChanged: _setBubble,
          ),
          const Divider(),
          _LinkTile(
            icon: Icons.accessibility_new,
            title: 'device_a11y_tile'.tr(),
            status: _device.isAccessibilityEnabled,
            enabledLabel: 'device_a11y_on'.tr(),
            disabledLabel: 'device_a11y_off'.tr(),
            onTap: () async {
              AppLogger.instance.log('device', 'opening accessibility settings');
              await _device.openAccessibilitySettings();
            },
          ),
          _LinkTile(
            icon: Icons.notifications_active_outlined,
            title: 'device_notifications_tile'.tr(),
            status: _device.isNotificationAccessEnabled,
            enabledLabel: 'device_notifications_on'.tr(),
            disabledLabel: 'device_notifications_off'.tr(),
            onTap: _device.openNotificationSettings,
          ),
          _LinkTile(
            icon: Icons.lock_outline,
            title: 'device_lock_tile'.tr(),
            status: _device.isDeviceSecure,
            enabledLabel: 'device_lock_secure'.tr(),
            disabledLabel: 'device_lock_none'.tr(),
            inverted: true,
            onTap: _device.openSecuritySettings,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.battery_saver_outlined),
            title: Text('device_battery_tile'.tr()),
            subtitle: Text('device_battery_desc'.tr()),
            trailing: const Icon(Icons.chevron_right),
            onTap: _device.openBatterySettings,
          ),
        ],
      ),
    );
  }
}

/// A settings row that opens a system screen and reports the platform state
/// (re-queried on every build, so coming back from Settings shows the truth).
class _LinkTile extends StatelessWidget {
  const _LinkTile({
    required this.icon,
    required this.title,
    required this.status,
    required this.enabledLabel,
    required this.disabledLabel,
    required this.onTap,
    this.inverted = false,
  });

  final IconData icon;
  final String title;

  /// Fresh platform check, run per build.
  final Future<bool> Function() status;
  final String enabledLabel;
  final String disabledLabel;

  /// For the lock tile: "enabled" (secure) is the *bad* state for voice open.
  final bool inverted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: status(),
      builder: (context, snapshot) {
        final value = snapshot.data ?? false;
        final good = inverted ? !value : value;
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            icon,
            color: good ? AppColors.emerald : AppColors.textLow,
          ),
          title: Text(title),
          subtitle: Text(value ? enabledLabel : disabledLabel),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );
      },
    );
  }
}
