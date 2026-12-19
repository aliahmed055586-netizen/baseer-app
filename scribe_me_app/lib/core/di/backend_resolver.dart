import '../config/app_config.dart';
import '../network/backend_api.dart';

/// A build has exactly one data source. An old preference cannot switch it.
class BackendResolver {
  const BackendResolver(this.current);
  final BackendApi current;
  bool get isMock => AppConfig.demo;
  String get label => current.label;
}
