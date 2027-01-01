/// Values the developer can change without releasing a new build.
/// app_kit has no SDK of its own: plug one in at startup (app_kit_firebase).
///
/// To add a variable: add a key and its default where the app sets it up,
/// then read it with one of the getters.
abstract class RemoteConfig {
  const RemoteConfig();

  /// The app-wide instance. Returns empty values until the app sets one.
  static RemoteConfig instance = const EmptyRemoteConfig();

  /// Downloads new values. Never throws: offline keeps the last ones.
  Future<void> refresh();

  /// '' when the key is unknown.
  String getString(String key);

  bool getBool(String key) => getString(key).trim().toLowerCase() == 'true';
  int getInt(String key, [int fallback = 0]) =>
      int.tryParse(getString(key).trim()) ?? fallback;
  double getDouble(String key, [double fallback = 0]) =>
      double.tryParse(getString(key).trim()) ?? fallback;
}

class EmptyRemoteConfig extends RemoteConfig {
  const EmptyRemoteConfig();

  @override
  Future<void> refresh() async {}

  @override
  String getString(String key) => '';
}
