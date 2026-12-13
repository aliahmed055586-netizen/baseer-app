import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/app_widgets.dart';
import '../../../../data/repositories/document_repository.dart';
import '../cubit/scan_cubit.dart';
import 'chat_screen.dart';
import '../../../../core/services/document_extraction_service.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../core/services/voice_ui_service.dart';

class FileHistoryScreen extends StatelessWidget {
  const FileHistoryScreen({super.key});

  static const String route = '/fileHistory';

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => ScanCubit(
        getIt<DocumentRepository>(),
        getIt<DocumentExtractionService>(),
        getIt<TtsService>(),
        getIt<VoiceUiService>(),
      )..loadRecent(),
      child: const _HistoryView(),
    );
  }
}

class _HistoryView extends StatefulWidget {
  const _HistoryView();

  @override
  State<_HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<_HistoryView> {
  final Set<String> _selected = {};
  bool _selectionMode = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_selectionMode ? '${_selected.length} ${'select'.tr()}' : 'file_history'.tr()),
        leading: _selectionMode
            ? IconButton(
                tooltip: 'cancel'.tr(),
                icon: const Icon(Icons.close),
                onPressed: () {
                  getIt<VoiceUiService>().announceControl('خروج من التحديد', role: 'زر');
                  setState(() {
                    _selectionMode = false;
                    _selected.clear();
                  });
                },
              )
            : null,
        actions: [
          if (!_selectionMode)
            IconButton(
              tooltip: 'select_all'.tr(),
              icon: const Icon(Icons.checklist),
              onPressed: () {
                getIt<VoiceUiService>().announceControl('تحديد ملفات للحذف', role: 'زر');
                setState(() => _selectionMode = true);
              },
            )
          else ...[
            IconButton(
              tooltip: 'select_all'.tr(),
              icon: const Icon(Icons.select_all),
              onPressed: () => setState(() {
                getIt<VoiceUiService>()
                    .announceControl('تحديد كل الملفات أو إلغاء التحديد', role: 'زر');
                final files = context.read<ScanCubit>().state.recent;
                if (_selected.length == files.length) {
                  _selected.clear();
                } else {
                  _selected
                    ..clear()
                    ..addAll(files.map((f) => f.id));
                }
              }),
            ),
            IconButton(
              tooltip: 'delete'.tr(),
              icon: const Icon(Icons.delete_outline, color: AppColors.danger),
              onPressed: _selected.isEmpty
                  ? null
                  : () {
                      getIt<VoiceUiService>().announceControl(
                        'حذف ${_selected.length} ${'files'.tr()}',
                        role: 'زر',
                      );
                      _confirmDelete();
                    },
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, 4),
            child: Semantics(
              textField: true,
              label: 'search'.tr(),
              hint: 'search'.tr(),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'search'.tr(),
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'clear'.tr(),
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            getIt<VoiceUiService>().announceControl('مسح البحث', role: 'زر');
                            setState(() => _query = '');
                          },
                        ),
                ),
                onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
              ),
            ),
          ),
          Expanded(
            child: BlocBuilder<ScanCubit, ScanState>(
              builder: (context, state) {
                final files = state.recent
                    .where((f) => _query.isEmpty || f.name.toLowerCase().contains(_query))
                    .toList();
                if (files.isEmpty) {
                  return BaseerEmptyState(
                    icon: Icons.folder_off_outlined,
                    title: 'no_files_yet'.tr(),
                    message: 'no_files_yet_body'.tr(),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                  itemCount: files.length,
                  itemBuilder: (context, index) {
                    final file = files[index];
                    final selected = _selected.contains(file.id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: AppCard(
                        border: selected
                            ? BorderSide(color: theme.colorScheme.primary, width: 2)
                            : null,
                        onTap: () {
                          if (_selectionMode) {
                            setState(() {
                              if (selected) {
                                _selected.remove(file.id);
                              } else {
                                _selected.add(file.id);
                              }
                            });
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute<String>(
                                builder: (_) => ChatScreen(file: file),
                              ),
                            );
                          }
                        },
                        onLongPress: () => setState(() {
                          _selectionMode = true;
                          _selected.add(file.id);
                        }),
                        child: Row(
                          children: [
                            if (_selectionMode)
                              Checkbox(value: selected, onChanged: (_) {}),
                            // Colour-coded vector badge per kind: shape differs too
                            // (document vs slides), so it reads without colour.
                            BaseerIconBadge(
                              icon: file.isPdf ? Icons.picture_as_pdf : Icons.slideshow,
                              color: file.isPdf ? AppColors.coral : AppColors.amber,
                              size: 46,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    file.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.label.copyWith(color: AppColors.textHi),
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      BaseerPill(
                                        label: file.isPdf ? 'PDF' : 'PPTX',
                                        color: file.isPdf ? AppColors.coral : AppColors.amber,
                                      ),
                                      BaseerPill(
                                        label: '${file.pages} ${'pages'.tr()}',
                                        color: AppColors.textLow,
                                        icon: Icons.description_outlined,
                                      ),
                                      BaseerPill(
                                        label: Formatters.relative(file.createdAt),
                                        color: AppColors.textLow,
                                        icon: Icons.schedule,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            // One tap to read this file aloud / open it.
                            Semantics(
                              button: true,
                              label: 'read_aloud'.tr(),
                              child: IconButton(
                                tooltip: 'read_aloud'.tr(),
                                icon: Icon(
                                  file.isPdf
                                      ? Icons.play_circle_outline
                                      : Icons.slideshow_outlined,
                                  color: AppColors.cyan,
                                  size: 28,
                                ),
                                onPressed: () {
                                  getIt<VoiceUiService>().announceControl(
                                    '${'read_aloud'.tr()} ${file.name}',
                                    role: 'زر',
                                  );
                                  Navigator.of(context).push(
                                    MaterialPageRoute<String>(
                                      builder: (_) => ChatScreen(file: file),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final count = _selected.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('are_you_sure'.tr()),
        content: Text('are_you_sure_you_want_to_delete_files'.tr(namedArgs: {'count': '$count'})),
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
    if (confirmed != true || !mounted) return;
    final cubit = context.read<ScanCubit>();
    final ids = _selected.toList();
    // Delete sequentially so one failure does not mask the rest.
    for (final id in ids) {
      await cubit.deleteFile(id);
    }
    getIt<AnalyticsService>().track(AnalyticsService.copyFileClicked, {'deleted': ids.length});
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _selectionMode = false;
    });
  }
}
