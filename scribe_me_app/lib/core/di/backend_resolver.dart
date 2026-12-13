import '../config/app_config.dart';
import '../cubit/dev_mode_cubit.dart';
import '../network/backend_api.dart';

/// Resolves which [BackendApi] implementation the data layer talks to.
///
/// The Dev Console (F15) flips [DevModeCubit.mode] at runtime; every repository
/// reads through this resolver, so switching mock → dev → prod is immediate and
/// requires no restart and no rebuild.
class BackendResolver {
  BackendResolver({
    required BackendApi mock,
    required BackendApi dev,
    required BackendApi prod,
    required DevModeCubit devMode,
  })  : _mock = mock,
        _dev = dev,
        _prod = prod,
        _devMode = devMode;

  final BackendApi _mock;
  final BackendApi _dev;
  final BackendApi _prod;
  final DevModeCubit _devMode;

  BackendApi get current => switch (_devMode.state.mode) {
        AppMode.mock => _mock,
        AppMode.dev => _dev,
        AppMode.prod => _prod,
      };

  BackendApi get mock => _mock;
  BackendApi get dev => _dev;
  BackendApi get prod => _prod;

  AppMode get mode => _devMode.state.mode;

  bool get isMock => mode == AppMode.mock;

  /// Short label used by the Dev Console header and error surfaces.
  String get label => current.label;
}
