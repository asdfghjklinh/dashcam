import 'package:app_kit/app_kit.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Starts Firebase and makes it the app's [Analytics.instance].
///
/// Reads GoogleService-Info.plist / google-services.json. Without them the app
/// still runs, with analytics off.
Future<void> useFirebaseAnalytics() async {
  try {
    await Firebase.initializeApp();
    Analytics.instance = FirebaseAnalyticsService(FirebaseAnalytics.instance);
  } catch (error, stack) {
    FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
  }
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
