import 'dart:io';

import 'package:app_kit/app_kit.dart';
import 'package:dashcam/dashcam/dashcam_analytics.dart';
import 'package:dashcam/dashcam/set_sys.dart';
import 'package:dashcam/media/mp4_info.dart';
import 'package:flutter_test/flutter_test.dart';

class _Recorder extends NoopAnalytics {
  final events = <(String, Map<String, Object?>)>[];

  @override
  Future<void> logEvent(String name, [Map<String, Object?> params = const {}]) async =>
      events.add((name, params));
}

class _Memory implements PendingRecordingStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String? next) async => value = next;
}

void main() {
  late Directory folder;
  late _Recorder log;
  late _Memory memory;

  DashcamAnalytics create() => DashcamAnalytics(
        analytics: log,
        pending: memory,
        recordingsFolder: () async => folder.path,
        readInfo: (_) async => const VideoInfo(
            duration: Duration(seconds: 12), hasAudio: true, frameRate: 29.97),
      );

  setUp(() {
    folder = Directory.systemTemp.createTempSync('analytics');
    File('${folder.path}/a.mov').writeAsBytesSync([1, 2, 3]);
    log = _Recorder();
    memory = _Memory();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  test('one recording is reported once, with why it ended', () async {
    final analytics = create()
      ..recordingStarted('/x/a.mov', const SetSys(), hasAudio: true)
      ..appHidden()
      ..recordingEnded()
      ..recordingEnded(EndReason.user);
    await analytics.idle;
    expect(log.events.map((e) => e.$1), ['record_start', 'record_end']);
    expect(log.events.last.$2['end_reason'], EndReason.background);
    expect(log.events.last.$2['fps'], 30);
    expect(memory.value, isNull);
  });

  test('a recording the app never saw end is reported on the next launch', () async {
    final first = create()..recordingStarted('/x/a.mov', const SetSys(), hasAudio: true);
    await first.idle;
    log.events.clear();

    final next = create()..recoverPending();
    await next.idle;
    expect(log.events.single.$2['end_reason'], EndReason.appClosed);
    expect(memory.value, isNull);
  });

  test('a missing file is also an error', () async {
    final analytics = create()
      ..recordingStarted('/x/gone.mov', const SetSys(), hasAudio: false)
      ..recordingEnded(EndReason.user);
    await analytics.idle;
    expect(log.events.last.$1, 'record_error');
    expect(log.events.last.$2['code'], 'missing');
  });

  test('parameters are made safe to send', () {
    expect(Analytics.clean({'a': true, 'b': null, 'c': 'x' * 200}),
        {'a': 1, 'c': 'x' * 100});
  });
}
