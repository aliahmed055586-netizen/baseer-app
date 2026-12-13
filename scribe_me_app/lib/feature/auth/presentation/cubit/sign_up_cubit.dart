import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/error/failures.dart';

class SignUpState extends Equatable {
  const SignUpState({
    this.email = '',
    this.username = '',
    this.password = '',
    this.confirmPassword = '',
    this.acceptedTerms = false,
    this.submitting = false,
    this.failure,
    this.success = false,
  });

  final String email;
  final String username;
  final String password;
  final String confirmPassword;
  final bool acceptedTerms;
  final bool submitting;
  final Failure? failure;
  final bool success;

  bool get canSubmit =>
      email.contains('@') &&
      username.length >= 3 &&
      password.length >= 8 &&
      password == confirmPassword &&
      acceptedTerms &&
      !submitting;

  SignUpState copyWith({
    String? email,
    String? username,
    String? password,
    String? confirmPassword,
    bool? acceptedTerms,
    bool? submitting,
    Failure? failure,
    bool? success,
    bool clearFailure = false,
  }) =>
      SignUpState(
        email: email ?? this.email,
        username: username ?? this.username,
        password: password ?? this.password,
        confirmPassword: confirmPassword ?? this.confirmPassword,
        acceptedTerms: acceptedTerms ?? this.acceptedTerms,
        submitting: submitting ?? this.submitting,
        failure: clearFailure ? null : (failure ?? this.failure),
        success: success ?? this.success,
      );

  @override
  List<Object?> get props =>
      [email, username, password, confirmPassword, acceptedTerms, submitting, failure, success];
}

class SignUpCubit extends Cubit<SignUpState> {
  SignUpCubit() : super(const SignUpState());

  void emailChanged(String v) => emit(state.copyWith(email: v.trim(), clearFailure: true));
  void usernameChanged(String v) => emit(state.copyWith(username: v.trim(), clearFailure: true));
  void passwordChanged(String v) => emit(state.copyWith(password: v, clearFailure: true));
  void confirmChanged(String v) => emit(state.copyWith(confirmPassword: v, clearFailure: true));
  void termsChanged(bool v) => emit(state.copyWith(acceptedTerms: v));
  void setSubmitting(bool v) => emit(state.copyWith(submitting: v));
  void fail(Failure failure) => emit(state.copyWith(submitting: false, failure: failure));
  void succeed() => emit(state.copyWith(submitting: false, success: true, clearFailure: true));

  /// Mirrors the studied validation copy keys so translations stay aligned.
  String? validateEmail() {
    if (state.email.isEmpty) return 'email_empty';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(state.email)) return 'invalid_email';
    return null;
  }

  String? validateUsername() {
    if (state.username.isEmpty) return 'username_empty';
    if (state.username.contains(' ')) return 'username_no_spaces';
    if (state.username.length < 3) return 'username_min_length';
    if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(state.username)) return 'username_invalid_chars';
    return null;
  }

  String? validatePassword() {
    if (state.password.isEmpty) return 'password_empty';
    if (state.password.contains(' ')) return 'password_no_spaces';
    if (state.password.length < 8) return 'password_min_length';
    if (!RegExp(r'[A-Za-z]').hasMatch(state.password) ||
        !RegExp(r'[0-9]').hasMatch(state.password)) {
      return 'password_must_contain_letters_numbers';
    }
    if (state.password.length > 64) return 'password_max_length';
    return null;
  }

  String? validateConfirm() {
    if (state.confirmPassword.isEmpty) return 'password_empty';
    if (state.confirmPassword != state.password) return 'not_match';
    return null;
  }
}
