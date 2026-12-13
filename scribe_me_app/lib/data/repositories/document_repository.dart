import 'package:dartz/dartz.dart';

import '../../core/di/backend_resolver.dart';
import '../../core/error/failures.dart';
import '../../core/models/document_models.dart';
import '../../core/services/app_logger.dart';

/// Smart Scan pipeline: upload → extraction → chat → DOCX export → history.
class DocumentRepository {
  DocumentRepository(this._resolver);

  final BackendResolver _resolver;

  Future<Either<Failure, ScannedFile>> upload({
    required String filePath,
    required ScannedFileType type,
    void Function(double progress)? onProgress,
  }) async {
    try {
      final file = await _resolver.current.uploadDocument(
        filePath: filePath,
        type: type,
        onProgress: onProgress,
      );
      return Right(file);
    } on Object catch (e) {
      AppLogger.instance.error('documents', e);
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, ScannedFile>> refresh(String id) async {
    try {
      return Right(await _resolver.current.fetchDocument(id));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, List<ScannedFile>>> history() async {
    try {
      return Right(await _resolver.current.fetchHistory());
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, Unit>> deleteFiles(List<String> ids) async {
    try {
      await _resolver.current.deleteDocuments(ids);
      return const Right(unit);
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, String>> exportDocx(ScannedFile file) async {
    try {
      return Right(await _resolver.current.exportDocx(file));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, String>> startChat({required String documentId, String? text}) async {
    try {
      return Right(
        await _resolver.current.initializeChat(documentId: documentId, documentText: text),
      );
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  /// Token stream for one chat turn. Errors surface through [onError] so the
  /// cubit can render a failure state mid-stream.
  Stream<String> streamChat({
    required String chatId,
    required String prompt,
    void Function(Object error)? onError,
  }) async* {
    try {
      yield* _resolver.current.streamChat(chatId: chatId, prompt: prompt);
    } on Object catch (e) {
      onError?.call(e);
    }
  }
}
