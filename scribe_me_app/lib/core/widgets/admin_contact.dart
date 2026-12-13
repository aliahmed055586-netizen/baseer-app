import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Drafts never contain profile data, credentials or session identifiers.
class AdminContact extends StatelessWidget {
  const AdminContact({super.key, required this.messageKey});
  final String messageKey;
  static const number = '01095860898';
  static Uri link(String message) =>
      Uri.https('wa.me', '/2$number', {'text': message});

  static Future<void> open(BuildContext context, String message) async {
    try {
      if (await launchUrl(link(message), mode: LaunchMode.externalApplication))
        return;
    } on Exception {
      // The selectable number remains accessible without a WhatsApp handler.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${'admin_unavailable'.tr()} $number')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      FilledButton.icon(
        onPressed: () => open(context, messageKey.tr()),
        icon: const Icon(Icons.chat_outlined),
        label: Text('admin_whatsapp'.tr(), textAlign: TextAlign.center),
      ),
      const SizedBox(height: 8),
      const SelectableText(number, semanticsLabel: '0 1 0 9 5 8 6 0 8 9 8'),
    ],
  );
}
