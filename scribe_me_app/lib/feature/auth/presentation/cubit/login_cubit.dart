import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/error/failures.dart';

class LoginState extends Equatable {
  const LoginState({
    this.email = '',
    this.password = '',
    this.remember = false,
    this.submitting = false,
    this.failure,
    this.success = false,
    this.passwordVisible = false,
  });

  final String email;
  final String password;
  final bool remember;
  final bool submitting;
  final Failure? failure;
  final bool success;
  final bool passwordVisible;

  bool get canSubmit => email.contains('@') && password.length >= 6 && !submitting;

  LoginState copyWith({
    String? email,
    String? password,
    bool? remember,
    bool? submitting,
    Failure? failure,
    bool? success,
    bool? passwordVisible,
    bool clearFailure = false,
  }) =>
      LoginState(
        email: email ?? this.email,
        password: password ?? this.password,
        remember: remember ?? this.remember,
        submitting: submitting ?? this.submitting,
        failure: clearFailure ? null : (failure ?? this.failure),
        success: success ?? this.success,
        passwordVisible: passwordVisible ?? this.passwordVisible,
      );

  @override
  List<Object?> get props => [email, password, remember, submitting, failure, success, passwordVisible];
}

/// Form-level state for the login screen (validation + submit state). The actual
/// session transition is performed by [SessionCubit].
class LoginCubit extends Cubit<LoginState> {
  LoginCubit() : super(const LoginState());

  void emailChanged(String value) => emit(state.copyWith(email: value.trim(), clearFailure: true));
  void passwordChanged(String value) => emit(state.copyWith(password: value, clearFailure: true));
  void rememberChanged(bool value) => emit(state.copyWith(remember: value));
  void togglePasswordVisibility() => emit(state.copyWith(passwordVisible: !state.passwordVisible));

  void setSubmitting(bool value) => emit(state.copyWith(submitting: value));

  void fail(Failure failure) => emit(state.copyWith(submitting: false, failure: failure));

  void succeed() => emit(state.copyWith(submitting: false, success: true, clearFailure: true));

  String? validateEmail() {
    final email = state.email;
    if (email.isEmpty) return 'email_empty';
    if (!email.contains('@') || !email.contains('.')) return 'invalid_email';
    return null;
  }

  String? validatePassword() {
    if (state.password.isEmpty) return 'password_empty';
    if (state.password.length < 6) return 'password_min_length';
    return null;
  }
}
