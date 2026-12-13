import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/models/document_models.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/voice_ui_service.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../data/repositories/document_repository.dart';

class ChatState {
  const ChatState({
    this.messages = const [],
    this.streaming = false,
    this.chatId,
    this.failure,
    this.prompts = const [],
  });

  final List<ChatMessage> messages;
  final bool streaming;
  final String? chatId;
  final String? failure;
  final List<String> prompts;

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? streaming,
    String? chatId,
    String? failure,
    List<String>? prompts,
  }) =>
      ChatState(
        messages: messages ?? this.messages,
        streaming: streaming ?? this.streaming,
        chatId: chatId ?? this.chatId,
        failure: failure,
        prompts: prompts ?? this.prompts,
      );
}

/// Document-scoped AI chat with streamed responses and follow-up prompt chips.
class ChatCubit extends Cubit<ChatState> {
  ChatCubit(this._documents, this._file) : super(const ChatState());

  final DocumentRepository _documents;
  final ScannedFile _file;
  StreamSubscription<String>? _subscription;

  static const List<String> _starterPrompts = [
    'Summarise this document',
    'List the key requirements',
    'What are the main risks?',
    'What is the timeline?',
  ];

  Future<void> start() async {
    final result = await _documents.startChat(documentId: _file.id, text: _file.extractedText);
    result.fold(
      (failure) => emit(state.copyWith(failure: failure.message)),
      (chatId) => emit(state.copyWith(
        chatId: chatId,
        prompts: _starterPrompts,
        messages: [
          ChatMessage(
            id: 'welcome',
            role: 'assistant',
            content: 'document_ready_message'.tr(namedArgs: {'name': _file.name}),
            createdAt: DateTime.now(),
          ),
        ],
      )),
    );
  }

  Future<void> send(String prompt) async {
    if (state.streaming || prompt.trim().isEmpty) return;
    final chatId = state.chatId;
    if (chatId == null) return;
    getIt<AnalyticsService>().track(AnalyticsService.askAiClicked, {'file': _file.id});

    final userMessage = ChatMessage(
      id: 'u${DateTime.now().microsecondsSinceEpoch}',
      role: 'user',
      content: prompt.trim(),
      createdAt: DateTime.now(),
    );
    final assistantId = 'a${DateTime.now().microsecondsSinceEpoch}';
    var messages = [
      ...state.messages,
      userMessage,
      ChatMessage(id: assistantId, role: 'assistant', content: '', streaming: true),
    ];
    emit(state.copyWith(messages: messages, streaming: true));

    final buffer = StringBuffer();
    final completer = Completer<void>();
    _subscription = _documents
        .streamChat(
          chatId: chatId,
          prompt: prompt.trim(),
          onError: (error) {
            emit(state.copyWith(failure: error.toString(), streaming: false));
            if (!completer.isCompleted) completer.complete();
          },
        )
        .listen(
      (chunk) {
        buffer.write(chunk);
        messages = messages
            .map((m) => m.id == assistantId
                ? m.copyWith(content: buffer.toString(), streaming: true)
                : m)
            .toList();
        emit(state.copyWith(messages: messages));
      },
      onDone: () {
        messages = messages
            .map((m) => m.id == assistantId
                ? m.copyWith(content: buffer.toString(), streaming: false)
                : m)
            .toList();
        emit(state.copyWith(messages: messages, streaming: false, prompts: _followUps(buffer.toString())));
        if (!completer.isCompleted) completer.complete();
      },
      onError: (Object error) {
        emit(state.copyWith(failure: error.toString(), streaming: false));
        if (!completer.isCompleted) completer.complete();
      },
      cancelOnError: true,
    );
    await completer.future;
  }

  List<String> _followUps(String answer) {
    if (answer.toLowerCase().contains('risk')) {
      return ['How are the risks mitigated?', 'Who owns each risk?'];
    }
    if (answer.toLowerCase().contains('timeline')) {
      return ['What happens in phase 2?', 'What is the review gate process?'];
    }
    return _starterPrompts;
  }

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    return super.close();
  }
}

class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key, required this.file});

  final ScannedFile file;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => ChatCubit(getIt<DocumentRepository>(), file)..start(),
      child: _ChatView(file: file),
    );
  }
}

class _ChatView extends StatefulWidget {
  const _ChatView({required this.file});

  final ScannedFile file;

  @override
  State<_ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<_ChatView> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.file.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'extract_text_only'.tr(),
            onPressed: () {
              getIt<VoiceUiService>().announceControl('عرض النص المستخرج', role: 'زر');
              _showText(context);
            },
            icon: const Icon(Icons.text_snippet_outlined),
          ),
          IconButton(
            tooltip: 'download'.tr(),
            onPressed: () async {
              getIt<VoiceUiService>().announceControl('تنزيل المستند', role: 'زر');
              final result = await getIt<DocumentRepository>().exportDocx(widget.file);
              if (!context.mounted) return;
              result.fold(
                (failure) => ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(failure.message))),
                (url) => ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('docx_export_started'.tr())),
                ),
              );
            },
            icon: const Icon(Icons.download_outlined),
          ),
        ],
      ),
      body: BlocConsumer<ChatCubit, ChatState>(
        listenWhen: (a, b) => a.messages.length != b.messages.length,
        listener: (_, __) => _scrollToEnd(),
        builder: (context, state) => Column(
          children: [
            if (state.failure != null)
              MaterialBanner(
                content: Text(state.failure!),
                actions: [
                  TextButton(
                    onPressed: () {
                      getIt<VoiceUiService>().announceControl('إعادة المحاولة', role: 'زر');
                      context.read<ChatCubit>().start();
                    },
                    child: Text('retry'.tr()),
                  ),
                ],
              ),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(AppSpacing.md),
                itemCount: state.messages.length,
                itemBuilder: (context, index) =>
                    _bubble(theme, state.messages[index], streaming: state.streaming),
              ),
            ),
            if (state.prompts.isNotEmpty && !state.streaming)
              SizedBox(
                height: 46,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                  itemCount: state.prompts.length,
                  separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.sm),
                  itemBuilder: (context, index) => ActionChip(
                    label: Text(state.prompts[index], overflow: TextOverflow.ellipsis),
                    // A suggested question is a button: it says what it is before
                    // it runs, so a listening user knows which one they picked.
                    onPressed: () {
                      getIt<VoiceUiService>()
                          .announceControl(state.prompts[index], role: 'اقتراح');
                      _controller.text = state.prompts[index];
                      _submit();
                    },
                  ),
                ),
              ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _submit(),
                        decoration: InputDecoration(hintText: 'type_your_question'.tr()),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    // 56dp, labelled, and spoken: the send button is the one control
                    // a blind user hits blind, several times per conversation.
                    Semantics(
                      button: true,
                      label: 'send'.tr(),
                      child: SizedBox(
                        width: AppSpacing.touch,
                        height: AppSpacing.touch,
                        child: Material(
                          color: state.streaming ? AppColors.surfaceHigh : AppColors.cyan,
                          borderRadius: BorderRadius.circular(AppSpacing.radius),
                          child: InkWell(
                            onTap: state.streaming
                                ? null
                                : () {
                                    getIt<VoiceUiService>().announceControl('إرسال', role: 'زر');
                                    _submit();
                                  },
                            borderRadius: BorderRadius.circular(AppSpacing.radius),
                            child: Center(
                              child: state.streaming
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: AppColors.textLow),
                                    )
                                  : const Icon(Icons.send, color: Color(0xFF04121F), size: 26),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    context.read<ChatCubit>().send(text);
  }

  void _showText(BuildContext context) {
    getIt<VoiceUiService>().announceOptions(
      ['extract_text_only'.tr(), 'copy'.tr()],
      heading: 'extract_text_only'.tr(),
    );
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, controller) => Column(
          children: [
            ListTile(
              title: Text(
                'extract_text_only'.tr(),
                style: AppTypography.section.copyWith(color: AppColors.textHi),
              ),
              trailing: Semantics(
                button: true,
                label: 'copy'.tr(),
                child: IconButton(
                  tooltip: 'copy'.tr(),
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    getIt<VoiceUiService>().announceControl('نسخ النص', role: 'زر');
                    Clipboard.setData(ClipboardData(text: widget.file.extractedText));
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text('copied_to_clipboard'.tr())));
                  },
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: controller,
                padding: const EdgeInsets.all(AppSpacing.md),
                child: SelectableText(
                  widget.file.extractedText,
                  style: AppTypography.body.copyWith(color: AppColors.textHi, height: 1.8),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One message. The two speakers are distinguished by shape (corner radius),
  /// side and colour, so the conversation reads without relying on colour alone.
  Widget _bubble(ThemeData theme, ChatMessage message, {required bool streaming}) {
    final waiting = message.content.isEmpty && streaming;
    return BaseerBubble(
      text: waiting ? 'thinking'.tr() : message.content,
      fromUser: message.isUser,
      pending: waiting,
    );
  }
}
