import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_widgets.dart';

/// Contact us: report an issue or suggest a feature. Opens the platform mail
/// client with a prefilled subject line (no backend dependency).
class ContactUsScreen extends StatelessWidget {
  const ContactUsScreen({super.key});

  static const String route = '/contactUs';
  static const String supportEmail = 'Support@scribeme.local';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('Contact us'.tr())),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          AppCard(
            onTap: () => _compose(context, 'report_issue_subject'.tr()),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bug_report_outlined, color: AppColors.danger),
              title: Text('report_an_issue'.tr()),
              subtitle: Text('report_an_issue_subtitle'.tr()),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppCard(
            onTap: () => _compose(context, 'feature_suggestion_subject'.tr()),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.lightbulb_outline, color: AppColors.accent),
              title: Text('suggest_a_feature'.tr()),
              subtitle: Text('suggest_a_feature_subtitle'.tr()),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('email_address'.tr(), style: theme.textTheme.bodySmall),
                const SizedBox(height: 2),
                SelectableText(supportEmail, style: theme.textTheme.titleSmall),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SectionHeader(title: 'social_media'.tr()),
          Row(
            children: [
              Expanded(
                child: AppCard(
                  onTap: () {
                    getIt<AnalyticsService>().track(AnalyticsService.facebookLinkClicked);
                    _open(context, 'https://www.facebook.com/');
                  },
                  child: const Center(child: Padding(
                    padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
                    child: Text('Facebook', textAlign: TextAlign.center),
                  )),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: AppCard(
                  onTap: () {
                    getIt<AnalyticsService>().track(AnalyticsService.instagramLinkClicked);
                    _open(context, 'https://www.instagram.com/');
                  },
                  child: const Center(child: Padding(
                    padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
                    child: Text('Instagram', textAlign: TextAlign.center),
                  )),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _compose(BuildContext context, String subject) async {
    final uri = Uri(
      scheme: 'mailto',
      path: supportEmail,
      query: 'subject=${Uri.encodeComponent('${'Baseer'} — $subject')}',
    );
    await _open(context, uri.toString());
  }

  Future<void> _open(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('cant_connect_check_internet'.tr())));
    }
  }
}

/// About: version, legal links and the share-the-app action.
class AboutUsScreen extends StatelessWidget {
  const AboutUsScreen({super.key});

  static const String route = '/aboutUs';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('about_us'.tr())),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          AppCard(
            child: Column(
              children: [
                Icon(Icons.graphic_eq, size: 48, color: theme.colorScheme.primary),
                const SizedBox(height: AppSpacing.sm),
                Text('app_name'.tr(), style: theme.textTheme.titleLarge),
                const SizedBox(height: AppSpacing.xs),
                FutureBuilder<PackageInfo>(
                  future: PackageInfo.fromPlatform(),
                  builder: (context, snapshot) => Text(
                    snapshot.data == null
                        ? ''
                        : '${'version'.tr()} ${snapshot.data!.version} (${snapshot.data!.buildNumber})',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          AppCard(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.share_outlined),
              title: Text('Share with friends'.tr()),
              subtitle: Text('share_app_message'.tr()),
              onTap: () => Share.share('share_app_message'.tr()),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppCard(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.privacy_tip_outlined),
              title: Text('privacy_policy'.tr()),
              onTap: () => _open(context, 'https://www.example.com/privacy-policy'),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppCard(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.description_outlined),
              title: Text('terms_of_service'.tr()),
              onTap: () => _open(context, 'https://www.example.com/terms'),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'about_attribution'.tr(),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('cant_connect_check_internet'.tr())));
    }
  }
}
