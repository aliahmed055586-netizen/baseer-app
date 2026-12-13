import 'package:dartz/dartz.dart';

import '../../core/di/backend_resolver.dart';
import '../../core/error/failures.dart';
import '../../core/models/system_models.dart';

/// Version gate (F14) and push-registration bookkeeping.
class SystemRepository {
  SystemRepository(this._resolver);

  final BackendResolver _resolver;

  Future<Either<Failure, VersionInfo>> checkVersion(String current) async {
    try {
      return Right(await _resolver.current.checkVersion(current));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<void> registerPush(String token) async {
    try {
      await _resolver.current.registerPushToken(token);
    } on Object catch (_) {
      // push registration is best-effort
    }
  }

  Future<void> unregisterPush(String token) async {
    try {
      await _resolver.current.unregisterPushToken(token);
    } on Object catch (_) {}
  }
}
