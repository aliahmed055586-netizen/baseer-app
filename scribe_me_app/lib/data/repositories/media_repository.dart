import 'package:dartz/dartz.dart';

import '../../core/di/backend_resolver.dart';
import '../../core/error/failures.dart';
import '../../core/models/media_models.dart';

/// Snap & Scribe + described/narrated video.
class MediaRepository {
  MediaRepository(this._resolver);

  final BackendResolver _resolver;

  Future<Either<Failure, List<String>>> prompts() async {
    try {
      return Right(await _resolver.current.fetchSnapPrompts());
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, MediaDescription>> describe({
    required List<String> paths,
    MediaKind kind = MediaKind.image,
    String? languageCode,
  }) async {
    try {
      return Right(
        await _resolver.current.describeMedia(
          paths: paths,
          kind: kind,
          languageCode: languageCode,
        ),
      );
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, MediaDescription>> describeLink(String url, {String? languageCode}) async {
    try {
      return Right(
        await _resolver.current.describeVideoLink(url: url, languageCode: languageCode),
      );
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, MediaDescription>> refresh(String id) async {
    try {
      return Right(await _resolver.current.fetchMediaDescription(id));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Stream<String> ask({
    required String mediaId,
    required String question,
    void Function(Object error)? onError,
  }) async* {
    try {
      yield* _resolver.current.askAboutMedia(mediaId: mediaId, question: question);
    } on Object catch (e) {
      onError?.call(e);
    }
  }
}
