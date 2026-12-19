import 'package:dio/dio.dart';
import 'package:equatable/equatable.dart';

/// Domain-level failures. Repositories return `Either<Failure, T>` (dartz),
/// which keeps error handling explicit in every cubit.
abstract class Failure extends Equatable {
  const Failure(this.message, {this.code});

  final String message;
  final String? code;

  @override
  List<Object?> get props => [message, code];
}

class ServerFailure extends Failure {
  const ServerFailure(super.message, {super.code, this.statusCode});
  final int? statusCode;
}

class NetworkFailure extends Failure {
  const NetworkFailure([super.message = 'No internet connection']) ;
}

class TimeoutFailure extends Failure {
  const TimeoutFailure([super.message = 'Request timed out']);
}

class CacheFailure extends Failure {
  const CacheFailure([super.message = 'Local storage failure']);
}

class AuthFailure extends Failure {
  /// All-optional positional params: Dart forbids mixing `[...]` with `{...}`,
  /// which the previous signature did (that parse error took the whole file with it).
  /// The `use_super_parameters` lint is suppressed deliberately: `code` is a named-only
  /// super parameter, so a super parameter and an explicit `super(...)` call cannot be combined.
  // ignore: use_super_parameters
  const AuthFailure([String message = 'Session expired', String? code])
      : super(message, code: code);
}

class ValidationFailure extends Failure {
  const ValidationFailure(super.message, {super.code});
}

class PermissionFailure extends Failure {
  const PermissionFailure(super.message, {super.code});
}

class QuotaFailure extends Failure {
  const QuotaFailure(super.message, {super.code = 'LIMIT_EXCEEDED'});
}

class MockFailure extends Failure {
  const MockFailure([super.message = 'Simulated failure']);
}

/// Maps any thrown object to a user-presentable failure.
Failure mapExceptionToFailure(Object error) {
  if (error is DioException) {
    if (error.error is Failure) return error.error! as Failure;
    if (error.type == DioExceptionType.connectionError) return const NetworkFailure();
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout) return const TimeoutFailure();
    final status = error.response?.statusCode;
    if (status == 401) return const AuthFailure('تعذر التحقق من بيانات الدخول.');
    return ServerFailure('تعذر إتمام الطلب. حاول مرة تانية.', statusCode: status);
  }
  final text = error.toString();
  if (text.contains('SocketException') || text.contains('Failed host lookup')) {
    return const NetworkFailure();
  }
  if (text.contains('TimeoutException') || text.contains('timed out')) {
    return const TimeoutFailure();
  }
  return ServerFailure(text, statusCode: null);
}
