import 'package:dartz/dartz.dart';

import '../../core/di/backend_resolver.dart';
import '../../core/error/failures.dart';
import '../../core/models/media_models.dart';
import '../../core/models/system_models.dart';

/// Live Assist: voice catalogue, session tokens and session recordings.
class LiveAssistRepository {
  LiveAssistRepository(this._resolver);

  final BackendResolver _resolver;

  Future<Either<Failure, List<VoiceModel>>> voices() async {
    try {
      return Right(await _resolver.current.fetchVoices());
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, String>> onboardingSpeech(String voiceId) async {
    try {
      return Right(await _resolver.current.fetchOnboardingSpeech(voiceId));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, LiveKitCredentials>> token({
    required String sessionId,
    required bool screenShare,
  }) async {
    try {
      return Right(
        await _resolver.current.fetchLiveKitToken(
          sessionId: sessionId,
          screenShare: screenShare,
        ),
      );
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, List<RecordingModel>>> recordings() async {
    try {
      return Right(await _resolver.current.fetchRecordings());
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, RecordingModel>> startRecording(String sessionId) async {
    try {
      return Right(await _resolver.current.startRecording(sessionId: sessionId));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, RecordingModel>> endRecording(String recordingId) async {
    try {
      return Right(await _resolver.current.endRecording(recordingId));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, String>> downloadUrl(String recordingId) async {
    try {
      return Right(await _resolver.current.fetchRecordingDownloadUrl(recordingId));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }
}
