import 'package:dartz/dartz.dart';

import '../../core/di/backend_resolver.dart';
import '../../core/error/failures.dart';
import '../../core/models/plan_model.dart';
import '../../core/models/user_model.dart';

class ProfileRepository {
  ProfileRepository(this._resolver);

  final BackendResolver _resolver;

  Future<Either<Failure, UserModel>> fetch() async {
    try {
      return Right(await _resolver.current.fetchProfile());
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, UserModel>> update({
    String? name,
    String? username,
    int? age,
    String? aiName,
    String? personality,
    String? preferredName,
    String? voiceId,
    String? responseSpeed,
    String? language,
    String? descriptionLanguage,
  }) async {
    try {
      final user = await _resolver.current.updatePersonality(
        aiName: aiName,
        personality: personality,
        preferredName: preferredName,
        voiceId: voiceId,
        responseSpeed: responseSpeed,
        language: language,
        descriptionLanguage: descriptionLanguage,
      );
      if (name != null || username != null || age != null) {
        final patched = await _resolver.current.updateProfile({
          if (name != null) 'name': name,
          if (username != null) 'username': username,
          if (age != null) 'age': age,
        });
        return Right(patched);
      }
      return Right(user);
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, UserModel>> subscribe(PlanModel plan) async {
    try {
      if (!_resolver.isMock) return const Left(ServerFailure('الدفع غير متاح حاليًا.'));
      final isMax = plan.type.isMax;
      final user = await _resolver.current.updateProfile({
        'plan_type': plan.type.id,
        'is_subscribed': true,
        'plan_name': plan.name,
        'plan_price': plan.priceLabel,
        'remaining_files': plan.filesPerMonth,
        'remaining_live_minutes': plan.liveAssistMinutes,
        'known_people_limit': isMax ? 20 : 10,
      });
      return Right(user);
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, UserModel>> restorePurchases() async {
    try {
      return Right(await _resolver.current.fetchProfile());
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, List<PlanModel>>> plans() async {
    try {
      return Right(await _resolver.current.fetchPlans());
    } on Object catch (e) {
      return Left(e is Failure ? e : mapExceptionToFailure(e));
    }
  }
}
