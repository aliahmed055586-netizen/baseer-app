import 'dart:io';
import 'package:flutter/services.dart';
import '../../../../core/services/vision_service.dart';
import 'package:equatable/equatable.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/error/failures.dart';
import '../../../../core/models/media_models.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../data/repositories/media_repository.dart';

class SnapState extends Equatable {
  const SnapState({
    this.busy = false,
    this.description,
    this.pickedPaths = const [],
    this.prompts = const [],
    this.failure,
    this.answering = false,
    this.answer = '',
  });

  final bool busy;
  final MediaDescription? description;
  final List<String> pickedPaths;
  final List<String> prompts;
  final Failure? failure;
  final bool answering;
  final String answer;

  SnapState copyWith({
    bool? busy,
    MediaDescription? description,
    List<String>? pickedPaths,
    List<String>? prompts,
    Failure? failure,
    bool? answering,
    String? answer,
    bool clearFailure = false,
  }) => SnapState(
    busy: busy ?? this.busy,
    description: description ?? this.description,
    pickedPaths: pickedPaths ?? this.pickedPaths,
    prompts: prompts ?? this.prompts,
    failure: clearFailure ? null : (failure ?? this.failure),
    answering: answering ?? this.answering,
    answer: answer ?? this.answer,
  );

  @override
  List<Object?> get props => [
    busy,
    description,
    pickedPaths,
    prompts,
    failure,
    answering,
    answer,
  ];
}

/// Snap & Scribe: capture/pick media → describe → ask follow-ups → narrated video.
class SnapCubit extends Cubit<SnapState> {
  SnapCubit(this._media, this._prefs, {VisionService? vision})
    : _vision = vision,
      super(const SnapState());

  final MediaRepository _media;
  final VisionService? _vision;
  int _generation = 0;
  final PrefsService _prefs;

  int get photosPerBatch => _prefs.faceConsentGiven ? 6 : 3;

  Future<void> loadPrompts() async {
    final id = _generation;
    final result = await _media.prompts();
    if (isClosed || id != _generation) return;
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (prompts) => emit(state.copyWith(prompts: prompts)),
    );
  }

  Future<void> pick({required bool fromCamera, bool multiple = false}) async {
    final picker = ImagePicker();
    try {
      if (multiple) {
        final shots = await picker.pickMultiImage(
          imageQuality: 88,
          limit: photosPerBatch,
        );
        if (shots.isEmpty) return;
        await describe(shots.map((x) => x.path).toList(), MediaKind.multiImage);
      } else {
        final shot = await picker.pickImage(
          source: fromCamera ? ImageSource.camera : ImageSource.gallery,
          imageQuality: 88,
        );
        if (shot == null) return;
        await describe([shot.path], MediaKind.image);
      }
    } on Object catch (e) {
      emit(state.copyWith(failure: ServerFailure('Could not read media: $e')));
    }
  }

  Future<void> pickVideo() async {
    final id = _generation;
    try {
      final file = await ImagePicker().pickVideo(source: ImageSource.gallery);
      if (file == null || isClosed || id != _generation) return;
      await describe([file.path], MediaKind.video);
    } on Object {
      if (!isClosed && id == _generation)
        emit(state.copyWith(failure: const ServerFailure('تعذر فتح الفيديو.')));
    }
  }

  Future<void> _video(String path, int id, VisionService vision) async {
    const channel = MethodChannel('baseer/files');
    final lines = <String>[];
    int count = 1;
    try {
      for (int index = 0; index < count; index++) {
        if (isClosed || id != _generation) return;
        final sample = await channel.invokeMapMethod<String, dynamic>(
          'videoFrame',
          {'path': path, 'index': index},
        );
        if (isClosed || id != _generation) return;
        if (sample == null) throw const FormatException();
        count = sample['count'] as int;
        if (count < 1 || count > 6) throw const FormatException();
        final sec = (sample['ms'] as int) ~/ 1000;
        final time = '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, "0")}';
        final result = await vision.describeMedia(
          sample['jpeg'] as Uint8List,
          video: true,
        );
        if (isClosed || id != _generation) return;
        if (!result.hasText) throw const FormatException();
        lines.add('$time — ${result.text!}');
      }
      emit(
        state.copyWith(
          busy: false,
          description: MediaDescription(
            id: 'samples-$id',
            kind: MediaKind.video,
            description:
                'وصف ${lines.length} لقطات بتوقيت تقريبي، من غير تحليل الصوت أو الأحداث بينها.\n${lines.join("\n")}',
            sourcePath: path,
          ),
        ),
      );
    } on Object {
      if (!isClosed && id == _generation)
        emit(
          state.copyWith(
            busy: false,
            failure: const ServerFailure('تعذر تحليل لقطات الفيديو.'),
          ),
        );
    }
  }

  Future<void> describe(List<String> paths, MediaKind kind) async {
    if (paths.isEmpty) return;
    final id = ++_generation;
    emit(SnapState(busy: true, pickedPaths: paths, prompts: state.prompts));
    final vision = _vision;
    if (vision != null && kind == MediaKind.video) {
      await _video(paths.first, id, vision);
      return;
    }
    if (vision != null &&
        (kind == MediaKind.image || kind == MediaKind.multiImage)) {
      try {
        final lines = <String>[];
        for (final path in paths) {
          if (isClosed || id != _generation) return;
          final bytes = await File(path).readAsBytes();
          if (isClosed || id != _generation) return;
          final result = await vision.describeMedia(bytes, video: false);
          if (!result.hasText) throw const ServerFailure('تعذر وصف الصورة.');
          lines.add(
            paths.length == 1
                ? result.text!
                : 'صورة ${lines.length + 1}: ${result.text!}',
          );
        }
        if (isClosed || id != _generation) return;
        emit(
          state.copyWith(
            busy: false,
            description: MediaDescription(
              id: 'local-$id',
              kind: kind,
              description: lines.join('\n'),
              sourcePath: paths.first,
            ),
          ),
        );
      } on Object {
        if (!isClosed && id == _generation)
          emit(
            state.copyWith(
              busy: false,
              failure: const ServerFailure('تعذر وصف الصورة.'),
            ),
          );
      }
      return;
    }
    final result = await _media.describe(
      paths: paths,
      kind: kind,
      languageCode: _prefs.descriptionLanguage,
    );
    if (isClosed || id != _generation) return;
    result.fold(
      (failure) => emit(state.copyWith(busy: false, failure: failure)),
      (media) {
        AppLogger.instance.log('snap', 'described ${paths.length} item(s)');
        emit(state.copyWith(busy: false, description: media));
      },
    );
  }

  Future<void> describeLink(String url) async {
    final id = ++_generation;
    emit(SnapState(busy: true, prompts: state.prompts));
    final result = await _media.describeLink(
      url,
      languageCode: _prefs.descriptionLanguage,
    );
    if (isClosed || id != _generation) return;
    result.fold(
      (failure) => emit(state.copyWith(busy: false, failure: failure)),
      (media) => emit(state.copyWith(busy: false, description: media)),
    );
  }

  /// Polls a processing video until the description + narration are ready.
  Future<void> pollUntilReady() async {
    final id = state.description?.id;
    if (id == null) return;
    for (var attempt = 0; attempt < 12; attempt++) {
      final result = await _media.refresh(id);
      final media = result.getOrElse(() => state.description!);
      emit(state.copyWith(description: media, busy: media.isProcessing));
      if (!media.isProcessing) return;
    }
    emit(
      state.copyWith(
        busy: false,
        failure: const TimeoutFailure('Narration is taking too long'),
      ),
    );
  }

  Future<void> ask(String question) async {
    final media = state.description;
    if (media == null || state.answering || question.trim().isEmpty) return;
    emit(state.copyWith(answering: true, answer: '', clearFailure: true));
    final vision = _vision;
    if (vision != null) {
      final id = _generation;
      try {
        if (media.kind == MediaKind.video ||
            media.kind == MediaKind.multiImage) {
          final reply = await vision.answerFromText(
            context: media.description,
            question: 'من وصف اللقطات المتاحة فقط: $question',
          );
          if (!isClosed && id == _generation)
            emit(
              state.copyWith(
                answering: false,
                answer: reply.text ?? 'تعذر الإجابة من وصف اللقطات.',
              ),
            );
          return;
        }
        if (state.pickedPaths.length != 1)
          throw const ServerFailure('اختر صورة واحدة.');
        final result = await vision.ask(
          await File(state.pickedPaths.single).readAsBytes(),
          question: question,
          arabic: true,
        );
        if (isClosed || id != _generation) return;
        emit(
          state.copyWith(
            answering: false,
            answer: result.text ?? 'تعذر الإجابة من الصورة.',
          ),
        );
      } on Object {
        if (!isClosed && id == _generation)
          emit(
            state.copyWith(
              answering: false,
              failure: const ServerFailure('تعذر الإجابة، جرب صورة واحدة.'),
            ),
          );
      }
      return;
    }
    final buffer = StringBuffer();
    await for (final chunk in _media.ask(
      mediaId: media.id,
      question: question,
      onError: (error) => emit(
        state.copyWith(answering: false, failure: ServerFailure('$error')),
      ),
    )) {
      buffer.write(chunk);
      emit(state.copyWith(answer: buffer.toString()));
    }
    emit(state.copyWith(answering: false));
  }

  void reset() {
    _generation++;
    emit(const SnapState());
  }
}
