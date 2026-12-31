import 'package:flutter/foundation.dart';

/// Where an app reports what happens. app_kit has no analytics SDK of its own:
/// plug one in at startup (see the app_kit_firebase package).
///
/// Never send personal data: no names, file paths, locations or free text.
abstract class Analytics {
  const Analytics();

  /// The app-wide instance. Does nothing until the app sets one.
  static Analytics instance = const NoopAnalytics();

  /// [name]: up to 40 letters, digits and underscores, starting with a letter.
  Future<void> logEvent(String name, [Map<String, Object?> params = const {}]);

  Future<void> logScreen(String name);

  /// A trait of this install, to split reports by. null removes it.
  Future<void> setUserProperty(String name, String? value);

  /// For a privacy switch.
  Future<void> setEnabled(bool enabled);

  /// Only text and numbers can be sent: true/false become 1/0, nulls are
  /// dropped, long text is cut, and at most 25 parameters are kept.
  static Map<String, Object> clean(Map<String, Object?> params) {
    final result = <String, Object>{};
    for (final MapEntry(:key, :value) in params.entries) {
      if (value == null || result.length == 25) continue;
      result[key] = switch (value) {
        bool() => value ? 1 : 0,
        num() => value,
        _ => _cut('$value', 100),
      };
    }
    return result;
  }

  static String _cut(String text, int max) =>
      text.length <= max ? text : text.substring(0, max);
}

class NoopAnalytics extends Analytics {
  const NoopAnalytics();

  @override
  Future<void> logEvent(String name, [Map<String, Object?> params = const {}]) async {
    if (kDebugMode) debugPrint('analytics: $name $params');
  }

  @override
  Future<void> logScreen(String name) async {}

  @override
  Future<void> setUserProperty(String name, String? value) async {}

  @override
  Future<void> setEnabled(bool enabled) async {}
}
