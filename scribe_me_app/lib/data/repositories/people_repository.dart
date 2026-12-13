import 'package:dartz/dartz.dart';

import '../../core/di/backend_resolver.dart';
import '../../core/error/failures.dart';
import '../../core/models/media_models.dart';

/// People / on-device face enrolment (S9).
class PeopleRepository {
  PeopleRepository(this._resolver);

  final BackendResolver _resolver;

  Future<Either<Failure, List<PersonModel>>> list() async {
    try {
      return Right(await _resolver.current.fetchKnownPersons());
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, PersonModel>> add({
    required String name,
    required String imagePath,
  }) async {
    try {
      return Right(await _resolver.current.addKnownPerson(name: name, imagePath: imagePath));
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, Unit>> remove(List<String> ids) async {
    try {
      await _resolver.current.deletePeople(ids);
      return const Right(unit);
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }
}
