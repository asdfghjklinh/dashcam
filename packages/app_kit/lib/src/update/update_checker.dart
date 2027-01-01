import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../remote_config/remote_config.dart';
import 'app_update.dart';
import 'semver.dart';

/// One remote variable per platform, so that releasing on one store never
/// prompts users of the other. Both hold the same JSON format.
abstract final class AppUpdateKeys {
  static const ios = 'app_update_ios';
  static const android = 'app_update_android';

  /// The variable this device reads. '' (never prompts) elsewhere.
  static String get current => switch (defaultTargetPlatform) {
        TargetPlatform.iOS => ios,
        TargetPlatform.android => android,
        _ => '',
      };
}

/// The newest version the user answered "Later" to.
abstract interface class DismissedUpdateStore {
  Future<String?> read();
  Future<void> write(String version);
}

class PrefsDismissedUpdateStore implements DismissedUpdateStore {
  static const _key = 'app_update_dismissed';

  @override
  Future<String?> read() => SharedPreferencesAsync().getString(_key);

  @override
  Future<void> write(String version) => SharedPreferencesAsync().setString(_key, version);
}

/// [evaluateUpdate] on the remote value, plus the memory of "Later".
class UpdateChecker {
  UpdateChecker({
    required this.currentVersion,
    String? key,
    RemoteConfig? config,
    DismissedUpdateStore? dismissed,
  })  : key = key ?? AppUpdateKeys.current,
        _config = config,
        dismissed = dismissed ?? PrefsDismissedUpdateStore();

  final Future<String> Function() currentVersion;
  final String key;
  final DismissedUpdateStore dismissed;
  final RemoteConfig? _config;

  RemoteConfig get config => _config ?? RemoteConfig.instance;

  /// Uses the values already on the device; call [RemoteConfig.refresh] for
  /// newer ones.
  Future<UpdateDecision> check() async {
    final decision = evaluateUpdate(
      currentVersion: await currentVersion(),
      json: config.getString(key),
    );
    if (decision.status != UpdateStatus.optional) return decision;
    final skipped = await dismissed.read();
    if (skipped == null) return decision;
    // Ask again only for a version newer than the one postponed.
    final newer = compareVersions(decision.latestVersion, skipped);
    return newer != null && newer <= 0 ? UpdateDecision.none : decision;
  }

  Future<void> postpone(UpdateDecision decision) => dismissed.write(decision.latestVersion);
}
