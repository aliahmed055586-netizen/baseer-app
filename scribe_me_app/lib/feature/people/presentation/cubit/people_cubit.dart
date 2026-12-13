import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/error/failures.dart';
import '../../../../core/models/media_models.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../data/repositories/people_repository.dart';

class PeopleState extends Equatable {
  const PeopleState({
    this.people = const [],
    this.loading = false,
    this.consentGiven = false,
    this.failure,
    this.slotsRemaining = 0,
    this.selectionMode = false,
    this.selected = const {},
  });

  final List<PersonModel> people;
  final bool loading;
  final bool consentGiven;
  final Failure? failure;
  final int slotsRemaining;
  final bool selectionMode;
  final Set<String> selected;

  PeopleState copyWith({
    List<PersonModel>? people,
    bool? loading,
    bool? consentGiven,
    Failure? failure,
    int? slotsRemaining,
    bool? selectionMode,
    Set<String>? selected,
    bool clearFailure = false,
  }) =>
      PeopleState(
        people: people ?? this.people,
        loading: loading ?? this.loading,
        consentGiven: consentGiven ?? this.consentGiven,
        failure: clearFailure ? null : (failure ?? this.failure),
        slotsRemaining: slotsRemaining ?? this.slotsRemaining,
        selectionMode: selectionMode ?? this.selectionMode,
        selected: selected ?? this.selected,
      );

  bool get canAddMore => slotsRemaining > 0;

  @override
  List<Object?> get props => [people, loading, consentGiven, failure, slotsRemaining, selectionMode, selected];
}

/// Known people (on-device face enrolment + recognition metadata).
class PeopleCubit extends Cubit<PeopleState> {
  PeopleCubit(this._repo, this._prefs)
      : super(PeopleState(consentGiven: _prefs.faceConsentGiven));

  final PeopleRepository _repo;
  final PrefsService _prefs;

  Future<void> load() async {
    emit(state.copyWith(loading: true, clearFailure: true));
    final result = await _repo.list();
    result.fold(
      (failure) => emit(state.copyWith(loading: false, failure: failure)),
      (people) => emit(state.copyWith(
        loading: false,
        people: people,
        slotsRemaining: (5 - people.length).clamp(0, 5),
      )),
    );
  }

  Future<void> acceptConsent() async {
    await _prefs.setFaceConsent(true);
    emit(state.copyWith(consentGiven: true));
  }

  Future<void> addPerson({required String name, required String imagePath}) async {
    emit(state.copyWith(loading: true, clearFailure: true));
    final result = await _repo.add(name: name, imagePath: imagePath);
    result.fold(
      (failure) => emit(state.copyWith(loading: false, failure: failure)),
      (person) {
        final people = [...state.people, person];
        emit(state.copyWith(
          loading: false,
          people: people,
          slotsRemaining: (state.slotsRemaining - 1).clamp(0, 5),
        ));
      },
    );
  }

  void toggleSelection(String id) {
    final selected = {...state.selected};
    if (!selected.remove(id)) selected.add(id);
    emit(state.copyWith(selected: selected, selectionMode: selected.isNotEmpty));
  }

  void clearSelection() => emit(state.copyWith(selected: const {}, selectionMode: false));

  void selectAll() =>
      emit(state.copyWith(selected: state.people.map((p) => p.id).toSet(), selectionMode: true));

  Future<void> deleteSelected() async {
    final ids = state.selected.toList();
    if (ids.isEmpty) return;
    emit(state.copyWith(loading: true, clearFailure: true));
    final result = await _repo.remove(ids);
    result.fold(
      (failure) => emit(state.copyWith(loading: false, failure: failure)),
      (_) => emit(state.copyWith(
        loading: false,
        people: state.people.where((p) => !ids.contains(p.id)).toList(),
        slotsRemaining: (state.slotsRemaining + ids.length).clamp(0, 5),
        selected: const {},
        selectionMode: false,
      )),
    );
  }
}
