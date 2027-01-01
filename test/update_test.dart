import 'package:app_kit/app_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const _json = '''
{"latest": "18.4.0", "min_supported": "10.0.0",
 "force_versions": ["12.3.2", "13.1.0"],
 "optional_versions": ["10.6.0", "9.0.0"], "message": "Hi"}
''';

class _Config extends RemoteConfig {
  _Config(this.value);
  String value;
  final asked = <String>[];

  @override
  Future<void> refresh() async {}

  @override
  String getString(String key) {
    asked.add(key);
    return value;
  }
}

class _Memory implements DismissedUpdateStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String version) async => value = version;
}

UpdateStatus _status(String current) =>
    evaluateUpdate(currentVersion: current, json: _json).status;

void main() {
  test('versions compare as numbers', () {
    expect(compareVersions('2.10.0', '2.2.0'), 1);
    expect(compareVersions('1.2', '1.2.0'), 0);
    expect(compareVersions('1.2.0+7', '1.3.0-beta'), -1);
    expect(compareVersions('abc', '1.0'), isNull);
  });

  test('priority of the rules', () {
    expect(_status('18.4.0'), UpdateStatus.none);
    expect(_status('19.0.0'), UpdateStatus.none);
    expect(_status('12.3.2'), UpdateStatus.force);
    expect(_status('10.6.0'), UpdateStatus.optional);
    expect(_status('9.0.0'), UpdateStatus.optional); // listed beats minimum
    expect(_status('9.9.9'), UpdateStatus.force);
    expect(_status('11.0.0'), UpdateStatus.optional);
  });

  test('bad config shows nothing and never throws', () {
    for (final json in ['', 'x', '[]', '{}', '{"latest": 5}']) {
      expect(evaluateUpdate(currentVersion: '1.0.0', json: json), UpdateDecision.none);
    }
    final partial = evaluateUpdate(
        currentVersion: '1.0.0',
        json: '{"latest": "2.0.0", "force_versions": "?", "message": 3}');
    expect(partial.status, UpdateStatus.optional);
    expect(partial.message, '');
  });

  test('each platform reads only its own variable', () async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final (platform, key) in [
      (TargetPlatform.iOS, 'app_update_ios'),
      (TargetPlatform.android, 'app_update_android'),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final config = _Config('');
      await UpdateChecker(
              currentVersion: () async => '1.0.0', config: config, dismissed: _Memory())
          .check();
      expect(config.asked, [key]);
    }
  });

  test('"Later" lasts until a newer version, but never skips a forced one', () async {
    final config = _Config(_json);
    var current = '11.0.0';
    final checker = UpdateChecker(
        currentVersion: () async => current, config: config, dismissed: _Memory());

    await checker.postpone(await checker.check());
    expect((await checker.check()).status, UpdateStatus.none);

    config.value = _json.replaceFirst('18.4.0', '18.5.0');
    expect((await checker.check()).status, UpdateStatus.optional);

    current = '12.3.2';
    config.value = _json;
    expect((await checker.check()).status, UpdateStatus.force);
  });
}
