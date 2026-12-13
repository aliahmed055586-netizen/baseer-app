import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/error/failures.dart';
import '../../../../core/models/user_model.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../../../../data/repositories/profile_repository.dart';

enum SessionStatus { unknown, unauthenticated, authenticated, expired }

class SessionState extends Equatable {
  const SessionState({
    this.status = SessionStatus.unknown,
    this.user,
    this.failure,
    this.busy = false,
  });

  final SessionStatus status;
  final UserModel? user;
  final Failure? failure;
  final bool busy;

  bool get isAuthenticated => status == SessionStatus.authenticated && user != null;
  bool get isExpired => status == SessionStatus.expired;

  SessionState copyWith({
    SessionStatus? status,
    UserModel? user,
    Failure? failure,
    bool? busy,
    bool clearFailure = false,
  }) =>
      SessionState(
        status: status ?? this.status,
        user: user ?? this.user,
        failure: clearFailure ? null : (failure ?? this.failure),
        busy: busy ?? this.busy,
      );

  @override
  List<Object?> get props => [status, user, failure, busy];
}

/// Global authentication/session state. Owns the current [UserModel] so every
/// feature (profile, quota, personalisation) reads one source of truth.
class SessionCubit extends Cubit<SessionState> {
  SessionCubit(this._auth, this._profile) : super(const SessionState());

  final AuthRepository _auth;
  final ProfileRepository _profile;

  Future<void> bootstrap() async {
    final hasSession = await _auth.hasSession();
    if (!hasSession) {
      emit(const SessionState(status: SessionStatus.unauthenticated));
      return;
    }
    // Fast path: paint from cache, then refresh in the background.
    final cached = await _auth.cachedUser();
    if (cached != null) {
      emit(SessionState(status: SessionStatus.authenticated, user: cached));
    }
    await refreshProfile(quiet: true);
  }

  Future<void> login({
    required String email,
    required String password,
    bool remember = false,
  }) async {
    emit(state.copyWith(busy: true, clearFailure: true));
    final result = await _auth.login(email: email, password: password, remember: remember);
    result.fold(
      (failure) => emit(state.copyWith(busy: false, failure: failure)),
      (session) => emit(
        SessionState(status: SessionStatus.authenticated, user: session.user),
      ),
    );
  }

  Future<void> register({
    required String email,
    required String password,
    required String username,
  }) async {
    emit(state.copyWith(busy: true, clearFailure: true));
    final result = await _auth.register(email: email, password: password, username: username);
    result.fold(
      (failure) => emit(state.copyWith(busy: false, failure: failure)),
      (session) => emit(SessionState(status: SessionStatus.authenticated, user: session.user)),
    );
  }

  Future<void> signInWithGoogle({required String idToken, String? email}) async {
    emit(state.copyWith(busy: true, clearFailure: true));
    final result = await _auth.signInWithGoogle(idToken: idToken, email: email);
    result.fold(
      (failure) => emit(state.copyWith(busy: false, failure: failure)),
      (session) => emit(SessionState(status: SessionStatus.authenticated, user: session.user)),
    );
  }

  Future<void> logout() async {
    await _auth.logout();
    emit(const SessionState(status: SessionStatus.unauthenticated));
    AppLogger.instance.log('session', 'signed out');
  }

  Future<void> refreshProfile({bool quiet = false}) async {
    if (!quiet) emit(state.copyWith(busy: true));
    final result = await _profile.fetch();
    result.fold(
      (failure) {
        AppLogger.instance.log('session', 'profile refresh failed: ${failure.message}');
        emit(state.copyWith(busy: false, failure: failure));
      },
      (user) => emit(
        SessionState(status: SessionStatus.authenticated, user: user),
      ),
    );
  }

  /// Applies a locally-refreshed user (from ProfileRepository) to session state.
  void updateUser(UserModel user) {
    emit(state.copyWith(status: SessionStatus.authenticated, user: user, clearFailure: true));
  }

  /// Called when the HTTP layer exhausts its refresh ladder.
  void markExpired() {
    if (state.status == SessionStatus.authenticated) {
      emit(state.copyWith(status: SessionStatus.expired, failure: const AuthFailure()));
    }
  }

  void clearExpiry() => emit(state.copyWith(status: SessionStatus.unauthenticated));
}
