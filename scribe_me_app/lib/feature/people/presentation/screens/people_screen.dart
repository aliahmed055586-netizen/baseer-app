import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/models/media_models.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/widgets/accessible_control.dart';
import '../../../../data/repositories/people_repository.dart';
import '../cubit/people_cubit.dart';
import 'guided_camera_screen.dart';

/// People: enrol faces so Live Assist can name the people around the user.
/// Biometric consent is collected once, up-front, and can be revoked here.
class PeopleScreen extends StatelessWidget {
  const PeopleScreen({super.key});

  static const String route = '/people';

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => PeopleCubit(getIt<PeopleRepository>(), getIt<PrefsService>())..load(),
      child: const _PeopleView(),
    );
  }
}

class _PeopleView extends StatelessWidget {
  const _PeopleView();

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<PeopleCubit, PeopleState>(
      listenWhen: (a, b) => a.failure != b.failure,
      listener: (context, state) {
        if (state.failure != null) {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(SnackBar(content: Text(state.failure!.message)));
        }
      },
      builder: (context, state) {
        if (!state.consentGiven) return const _ConsentGate();
        return Scaffold(
          appBar: AppBar(
            title: Text(state.selectionMode
                ? '${state.selected.length} ${'select'.tr()}'
                : 'people'.tr()),
            leading: state.selectionMode
                ? AccessibleControl(
                    label: 'close'.tr(),
                    onTap: () => context.read<PeopleCubit>().clearSelection(),
                    child: const SizedBox(
                      width: AppSpacing.touch,
                      height: AppSpacing.touch,
                      child: Center(child: Icon(Icons.close)),
                    ),
                  )
                : null,
            actions: [
              if (state.selectionMode)
                AccessibleControl(
                  label: 'delete_person'.tr(),
                  onTap: () => _confirmDelete(context),
                  child: const SizedBox(
                    width: AppSpacing.touch,
                    height: AppSpacing.touch,
                    child: Center(
                      child: Icon(Icons.delete_outline, color: AppColors.coral),
                    ),
                  ),
                )
              else
                AccessibleControl(
                  label: 'select_all'.tr(),
                  onTap: () => context.read<PeopleCubit>().selectAll(),
                  child: const SizedBox(
                    width: AppSpacing.touch,
                    height: AppSpacing.touch,
                    child: Center(child: Icon(Icons.select_all)),
                  ),
                ),
            ],
          ),
          floatingActionButton: state.canAddMore
              ? SizedBox(
                  width: 236,
                  child: BaseerPrimaryButton(
                    label: 'add_person'.tr(),
                    icon: Icons.person_add_alt,
                    onPressed: () => _add(context),
                  ),
                )
              : null,
          body: Column(
            children: [
              Padding(
                padding: AppSpacing.screenPadding,
                child: BaseerCard(
                  semanticLabel:
                      'slots_remaining'.tr(namedArgs: {'count': '${state.slotsRemaining}'}),
                  child: Row(
                    children: [
                      const BaseerIconBadge(
                        icon: Icons.sentiment_satisfied_alt,
                        size: 44,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Text(
                          'slots_remaining'.tr(namedArgs: {'count': '${state.slotsRemaining}'}),
                          style: AppTypography.body.copyWith(color: AppColors.textMid),
                        ),
                      ),
                      BaseerPill(
                        label: '${state.people.length}',
                        icon: Icons.people_outline,
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: state.loading && state.people.isEmpty
                    ? const Center(
                        child: CircularProgressIndicator(semanticsLabel: 'جارٍ التحميل'),
                      )
                    : state.people.isEmpty
                        ? BaseerEmptyState(
                            icon: Icons.person_search,
                            title: 'no_people_added_yet'.tr(),
                            message: 'people_recognition_desc'.tr(),
                            action: BaseerPrimaryButton(
                              label: 'add_person'.tr(),
                              icon: Icons.person_add_alt,
                              onPressed: () => _add(context),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsetsDirectional.fromSTEB(18, 0, 18, 96),
                            itemCount: state.people.length,
                            itemBuilder: (context, index) {
                              final person = state.people[index];
                              final selected = state.selected.contains(person.id);
                              final enrolled = _hasPhoto(person);
                              return Padding(
                                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                                child: GestureDetector(
                                  onLongPress: () =>
                                      context.read<PeopleCubit>().toggleSelection(person.id),
                                  child: BaseerCard(
                                    onTap: state.selectionMode
                                        ? () => context
                                            .read<PeopleCubit>()
                                            .toggleSelection(person.id)
                                        : null,
                                    borderColor: selected ? AppColors.cyan : null,
                                    glow: selected ? AppColors.cyan : null,
                                    semanticLabel: person.name,
                                    speakLabel:
                                        selected ? '${person.name}، محدد' : person.name,
                                    padding: const EdgeInsets.all(14),
                                    child: Row(
                                      children: [
                                        if (state.selectionMode)
                                          SizedBox(
                                            width: AppSpacing.touch,
                                            height: AppSpacing.touch,
                                            child: Checkbox(
                                              value: selected,
                                              semanticLabel: 'تحديد ${person.name}',
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize.padded,
                                              onChanged: (_) => context
                                                  .read<PeopleCubit>()
                                                  .toggleSelection(person.id),
                                            ),
                                          ),
                                        _avatar(person),
                                        const SizedBox(width: AppSpacing.md),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                person.name,
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTypography.section
                                                    .copyWith(color: AppColors.textHi),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                'recognized_people'.tr(),
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTypography.bodySmall
                                                    .copyWith(color: AppColors.textLow),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: AppSpacing.sm),
                                        BaseerPill(
                                          label: enrolled ? 'مسجَّل' : 'بحاجة لصورة',
                                          color: enrolled ? AppColors.emerald : AppColors.amber,
                                        ),
                                        const SizedBox(width: AppSpacing.sm),
                                        AccessibleControl(
                                          label: 'delete_person'.tr(),
                                          onTap: () {
                                            context
                                                .read<PeopleCubit>()
                                                .toggleSelection(person.id);
                                            _confirmDelete(context);
                                          },
                                          child: const SizedBox(
                                            width: AppSpacing.touch,
                                            height: AppSpacing.touch,
                                            child: Center(
                                              child: Icon(
                                                Icons.delete_outline,
                                                color: AppColors.textLow,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The face image stored for this person — the visible enrolment state.
  bool _hasPhoto(PersonModel person) =>
      (person.imagePath ?? person.thumbnailPath) != null;

  Widget _avatar(PersonModel person) {
    final path = person.thumbnailPath ?? person.imagePath;
    if (path != null && File(path).existsSync()) {
      return Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.cyan, width: 2),
          image: DecorationImage(image: FileImage(File(path)), fit: BoxFit.cover),
        ),
      );
    }
    return Container(
      width: 52,
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.cyan.withValues(alpha: 0.14),
        border: Border.all(color: AppColors.cyan, width: 2),
      ),
      child: Text(
        person.name.isNotEmpty ? person.name.characters.first.toUpperCase() : '?',
        style: AppTypography.section.copyWith(color: AppColors.cyan),
      ),
    );
  }

  Future<void> _add(BuildContext context) async {
    getIt<AnalyticsService>().track(AnalyticsService.addPersonClicked);
    final captured = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const GuidedCameraScreen()),
    );
    if (captured == null || !context.mounted) return;
    final name = await _askName(context);
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    await context.read<PeopleCubit>().addPerson(name: name.trim(), imagePath: captured);
  }

  Future<String?> _askName(BuildContext context) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('enter_person_name'.tr()),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: 'name'.tr()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text('add_person'.tr()),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final cubit = context.read<PeopleCubit>();
    final count = cubit.state.selected.length;
    if (count == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('are_you_sure_delete_person'.tr()),
        content: Text('are_you_sure_you_want_to_delete_people'.tr(namedArgs: {'count': '$count'})),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('no'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('yes'.tr()),
          ),
        ],
      ),
    );
    if (confirmed == true) await cubit.deleteSelected();
  }
}

/// One-time biometric consent sheet (mirrors the studied app's consent copy
/// structure with original wording).
class _ConsentGate extends StatelessWidget {
  const _ConsentGate();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('face_recognition_consent'.tr())),
      body: ListView(
        padding: const EdgeInsetsDirectional.fromSTEB(18, 18, 18, 28),
        children: [
          const Center(
            child: BaseerIconBadge(
              icon: Icons.privacy_tip_outlined,
              size: 88,
              iconSize: 42,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'before_uploading_photos'.tr(),
            textAlign: TextAlign.center,
            style: AppTypography.title.copyWith(color: AppColors.textHi),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'people_recognition_desc'.tr(),
            textAlign: TextAlign.center,
            style: AppTypography.body.copyWith(color: AppColors.textMid),
          ),
          const SizedBox(height: AppSpacing.lg),
          for (final key in [
            'consent_point_control',
            'consent_point_storage',
            'consent_point_delete',
            'consent_point_no_sharing',
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.verified_user_outlined, size: 20, color: AppColors.emerald),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      key.tr(),
                      style: AppTypography.bodySmall.copyWith(color: AppColors.textMid),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.lg),
          BaseerPrimaryButton(
            label: 'i_understand_confirm'.tr(),
            icon: Icons.verified_user_outlined,
            onPressed: () => context.read<PeopleCubit>().acceptConsent(),
          ),
          const SizedBox(height: AppSpacing.sm),
          BaseerPrimaryButton(
            label: 'not_now'.tr(),
            tone: BaseerButtonTone.quiet,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}
