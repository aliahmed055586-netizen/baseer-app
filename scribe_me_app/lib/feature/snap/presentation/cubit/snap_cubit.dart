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
  }) =>
      SnapState(
        busy: busy ?? this.busy,
        description: description ?? this.description,
        pickedPaths: pickedPaths ?? this.pickedPaths,
        prompts: prompts ?? this.prompts,
        failure: clearFailure ? null : (failure ?? this.failure),
        answering: answering ?? this.answering,
        answer: answer ?? this.answer,
      );

  @override
  List<Object?> get props => [busy, description, pickedPaths, prompts, failure, answering, answer];
}

/// Snap & Scribe: capture/pick media → describe → ask follow-ups → narrated video.
class SnapCubit extends Cubit<SnapState> {
  SnapCubit(this._media, this._prefs) : super(const SnapState());

  final MediaRepository _media;
  final PrefsService _prefs;

  int get photosPerBatch => _prefs.faceConsentGiven ? 6 : 3;

  Future<void> loadPrompts() async {
    final result = await _media.prompts();
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (prompts) => emit(state.copyWith(prompts: prompts)),
    );
  }

  Future<void> pick({required bool fromCamera, bool multiple = false}) async {
    final picker = ImagePicker();
    try {
      if (multiple) {
        final shots = await picker.pickMultiImage(imageQuality: 88, limit: photosPerBatch);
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

  Future<void> describe(List<String> paths, MediaKind kind) async {
    if (paths.isEmpty) return;
    emit(state.copyWith(busy: true, pickedPaths: paths, clearFailure: true));
    final result = await _media.describe(
      paths: paths,
      kind: kind,
      languageCode: _prefs.descriptionLanguage,
    );
    result.fold(
      (failure) => emit(state.copyWith(busy: false, failure: failure)),
      (media) {
        AppLogger.instance.log('snap', 'described ${paths.length} item(s)');
        emit(state.copyWith(busy: false, description: media));
      },
    );
  }

  Future<void> describeLink(String url) async {
    emit(state.copyWith(busy: true, clearFailure: true));
    final result = await _media.describeLink(url, languageCode: _prefs.descriptionLanguage);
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
    emit(state.copyWith(busy: false, failure: const TimeoutFailure('Narration is taking too long')));
  }

  Future<void> ask(String question) async {
    final media = state.description;
    if (media == null || question.trim().isEmpty) return;
    emit(state.copyWith(answering: true, answer: ''));
    final buffer = StringBuffer();
    await for (final chunk in _media.ask(
      mediaId: media.id,
      question: question,
      onError: (error) => emit(state.copyWith(answering: false, failure: ServerFailure('$error'))),
    )) {
      buffer.write(chunk);
      emit(state.copyWith(answer: buffer.toString()));
    }
    emit(state.copyWith(answering: false));
  }

  void reset() => emit(const SnapState());
}
