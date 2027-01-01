import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'semver.dart';

enum UpdateStatus {
  /// The app cannot be used until it is updated.
  force,

  /// Suggested; the user may postpone.
  optional,

  none,
}

/// The JSON of an app update variable (see AppUpdateKeys).
@immutable
class AppUpdateConfig {
  const AppUpdateConfig({
    required this.latest,
    this.minSupported,
    this.forceVersions = const [],
    this.optionalVersions = const [],
    this.message = '',
  });

  /// null when the text is not usable: not a JSON object, or no valid
  /// "latest". Other bad or missing fields are simply ignored.
  static AppUpdateConfig? tryParse(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      final latest = _version(json['latest']);
      if (latest == null) return null;
      final message = json['message'];
      return AppUpdateConfig(
        latest: latest,
        minSupported: _version(json['min_supported']),
        forceVersions: _versions(json['force_versions']),
        optionalVersions: _versions(json['optional_versions']),
        message: message is String ? message.trim() : '',
      );
    } on FormatException {
      return null;
    }
  }

  static String? _version(Object? raw) =>
      raw is String && parseVersion(raw) != null ? raw.trim() : null;

  static List<String> _versions(Object? raw) =>
      raw is List ? [for (final item in raw) ?_version(item)] : const [];

  final String latest;
  final String? minSupported;
  final List<String> forceVersions;
  final List<String> optionalVersions;
  final String message;
}

/// What to show the user.
@immutable
class UpdateDecision {
  const UpdateDecision(
    this.status, {
    this.currentVersion = '',
    this.latestVersion = '',
    this.message = '',
  });

  static const none = UpdateDecision(UpdateStatus.none);

  final UpdateStatus status;
  final String currentVersion;
  final String latestVersion;

  /// '' means: show the app's own default text.
  final String message;

  @override
  bool operator ==(Object other) =>
      other is UpdateDecision &&
      other.status == status &&
      other.currentVersion == currentVersion &&
      other.latestVersion == latestVersion &&
      other.message == message;

  @override
  int get hashCode => Object.hash(status, currentVersion, latestVersion, message);
}

/// Never throws. Anything unreadable gives [UpdateDecision.none], so a typo in
/// the console cannot lock users out.
UpdateDecision evaluateUpdate({required String currentVersion, required String json}) {
  final config = AppUpdateConfig.tryParse(json);
  if (config == null) return UpdateDecision.none;
  final toLatest = compareVersions(currentVersion, config.latest);
  // Also covers a release that is newer than the config.
  if (toLatest == null || toLatest >= 0) return UpdateDecision.none;

  bool listed(List<String> versions) =>
      versions.any((v) => compareVersions(currentVersion, v) == 0);
  final minimum = config.minSupported;

  final UpdateStatus status;
  if (listed(config.forceVersions)) {
    status = UpdateStatus.force;
  } else if (listed(config.optionalVersions)) {
    status = UpdateStatus.optional;
  } else if (minimum != null && compareVersions(currentVersion, minimum)! < 0) {
    status = UpdateStatus.force;
  } else {
    status = UpdateStatus.optional;
  }
  return UpdateDecision(
    status,
    currentVersion: currentVersion,
    latestVersion: config.latest,
    message: config.message,
  );
}
