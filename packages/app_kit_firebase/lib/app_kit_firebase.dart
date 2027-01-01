import 'package:app_kit/app_kit.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

/// Starts Firebase and makes it the app's [Analytics.instance].
///
/// Reads GoogleService-Info.plist / google-services.json. Without them the app
/// still runs, with analytics off.
Future<void> useFirebaseAnalytics() => _guard(() async {
      await _initialize();
      Analytics.instance = FirebaseAnalyticsService(FirebaseAnalytics.instance);
    });

/// Makes Firebase the app's [RemoteConfig.instance]. Reads nothing from the
/// network: call [RemoteConfig.refresh] for that.
///
/// [defaults] apply until a value has been downloaded.
Future<void> useFirebaseRemoteConfig({Map<String, Object> defaults = const {}}) =>
    _guard(() async {
      await _initialize();
      final remote = FirebaseRemoteConfig.instance;
      await remote.setConfigSettings(RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 10),
        // Downloads are throttled by Firebase; test builds need no wait.
        minimumFetchInterval: kDebugMode ? Duration.zero : const Duration(hours: 1),
      ));
      await remote.setDefaults(defaults);
      RemoteConfig.instance = FirebaseRemoteConfigService(remote);
    });

/// Both services share one start, even when asked for at the same time.
Future<FirebaseApp>? _app;
Future<FirebaseApp> _initialize() => _app ??= Firebase.initializeApp();

Future<void> _guard(Future<void> Function() setUp) async {
  try {
    await setUp();
  } catch (error, stack) {
    FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
  }
}

class FirebaseRemoteConfigService extends RemoteConfig {
  const FirebaseRemoteConfigService(this._remote);

  final FirebaseRemoteConfig _remote;

  @override
  Future<void> refresh() async {
    try {
      if (await _remote.fetchAndActivate()) RemoteConfig.updates.value++;
    } catch (error) {
      debugPrint('remote config fetch failed: $error');
    }
  }

  @override
  String getString(String key) => _remote.getString(key);
}

/// A failed report must never break the app, so every call swallows errors.
class FirebaseAnalyticsService extends Analytics {
  const FirebaseAnalyticsService(this._firebase);

  final FirebaseAnalytics _firebase;

  @override
  Future<void> logEvent(String name, [Map<String, Object?> params = const {}]) {
    final clean = Analytics.clean(params);
    return _safely(
        () => _firebase.logEvent(name: name, parameters: clean.isEmpty ? null : clean));
  }

  @override
  Future<void> logScreen(String name) =>
      _safely(() => _firebase.logScreenView(screenName: name));

  @override
  Future<void> setUserProperty(String name, String? value) =>
      _safely(() => _firebase.setUserProperty(name: name, value: value));

  @override
  Future<void> setEnabled(bool enabled) =>
      _safely(() => _firebase.setAnalyticsCollectionEnabled(enabled));

  Future<void> _safely(Future<void> Function() call) async {
    try {
      await call();
    } catch (error) {
      debugPrint('analytics failed: $error');
    }
  }
}
