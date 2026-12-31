import 'package:app_kit/app_kit.dart';
import 'package:dashcam/dashcam/recording_store.dart';
import 'package:dashcam/dashcam/set_sys.dart';
import 'package:dashcam/features/home/recording_timer.dart';
import 'package:dashcam/strings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ADAS switches keep their models consistent', () {
    final off = const SetSys()
        .withDetectCar(DetectLevel.turnOff)
        .withDetectLane(DetectLevel.turnOff);
    expect(off.showCarBounding, isFalse);
    expect(off.boundingLabel, BoundingLabel.turnOff);
    expect(off.showLaneBounding, isFalse);

    expect(off.withCarBounding(true).aiDetectCar, DetectLevel.veryLow);
    expect(off.withBoundingLabel(BoundingLabel.showBoth).aiDetectCar, DetectLevel.veryLow);
    expect(off.withLaneBounding(true).aiDetectLane, DetectLevel.veryLow);
    expect(off.withDetectCar(DetectLevel.high).showCarBounding, isFalse);

    final sound = off.withDistanceSound(true);
    expect([sound.aiDetectCar, sound.aiDetectLane], [DetectLevel.veryLow, DetectLevel.veryLow]);
    expect(sound.withDistanceSound(false).aiDetectCar, DetectLevel.veryLow);
    expect(sound.withDetectCar(DetectLevel.turnOff).soundDistanceAlert, isFalse);
    expect(sound.withDetectLane(DetectLevel.turnOff).soundDistanceAlert, isFalse);
  });

  test('minimum speed is always below the maximum', () {
    final s = const SetSys().withSpeedMax(100);
    expect(s.withSpeedMin(100).speedMin, 99);
    expect(s.withSpeedMin(99).stepSpeedMin(1).speedMin, 99);
    expect(s.withSpeedMin(99).stepSpeedMax(-1).speedMax, 100);
    expect(s.withSpeedMin(150).speedMin, 99);
  });

  test('0 and a switched-off limit both mean no warning', () {
    final onlyMin = const SetSys().withMaxAlert(false);
    expect([onlyMin.speedMax, onlyMin.speedMin, onlyMin.speedAlert], [0, 80, true]);
    expect(onlyMin.withMinAlert(false).speedAlert, isFalse);
    expect(const SetSys().withSpeedMax(0).speedMin, 80);

    final street = const SetSys().copyWith(roadType: RoadType.street);
    expect([street.minAlertOn, street.speedMin], [false, 0]);
    expect(street.withMinAlert(true).speedMin, 0);
    final set = street.withMinAlert(true).withSpeedMin(30);
    expect(SetSys.fromJson(set.toJson()).speedMin, 30);
  });

  test('speed limit defaults follow road type and unit', () {
    const highway = SetSys();
    expect(highway.roadType, RoadType.highway);
    expect([highway.speedMax, highway.speedMin], [120, 80]);
    final mph = highway.copyWith(speedUnit: SpeedUnit.mph);
    expect([mph.speedMax, mph.speedMin], [75, 50]);
    final street = highway.copyWith(roadType: RoadType.street);
    expect([street.speedMax, street.speedMin], [80, 0]);
    expect(street.speedAlert, isTrue);
  });

  test('custom speed limits convert without drifting', () {
    final s = const SetSys().withSpeedMax(100);
    final mph = s.copyWith(speedUnit: SpeedUnit.mph);
    expect(mph.speedMax, 60);
    expect(mph.copyWith(speedUnit: SpeedUnit.kmh).speedMax, 100);
    expect(s.copyWith(roadType: RoadType.street).speedMax, 80);
    expect(SetSys.fromJson(s.toJson()).speedMax, 100);
    expect(s.withSpeedMax(null).speedMax, 120);
  });

  test('native gets only what it uses', () {
    final s = const SetSys().withSpeedMax(100);
    final sent = s.toNativeJson();
    expect(sent['speedMax'], 100);
    expect(sent.keys.where((k) => k.startsWith('custom') || k.startsWith('maxAlert')), isEmpty);
    // Flat values only, so the "did anything change?" check works.
    expect(sent.values.whereType<Map<Object?, Object?>>(), isEmpty);
    expect(s.toJson()['customMaxHighway'], isNotNull);
  });

  test('SetSys survives a JSON round trip', () {
    const original = SetSys(
      resolution: VideoResolution.k4,
      roadType: RoadType.highway,
      laneRunPattern: '8:4',
      recordAudio: false,
    );
    expect(SetSys.fromJson(original.toJson()).toJson(), original.toJson());
  });

  test('bad stored values fall back to defaults', () {
    final s = SetSys.fromJson({'resolution': '999p', 'showCarBounding': 'yes'});
    expect(s.resolution, VideoResolution.p720);
    expect(s.showCarBounding, isTrue);
  });

  test('recording names sort by time', () {
    final time = DateTime(2026, 12, 24, 0, 26, 5, 7);
    expect(RecordingStore.fileName('aDashcam', time, extension: '.mov'),
        'aDashcam_20261224_002605_007.mov');
    expect(RecordingStore.fileName('../a/b', time, extension: '.mp4'),
        '_a_b_20261224_002605_007.mp4');
  });

  test('font size adds two points either way', () {
    double body(AppFontSize size) =>
        OffsetTextScaler(TextScaler.noScaling, size.delta).scale(17);
    expect(AppFontSize.values.map(body), [15, 17, 19]);
    expect(SetApp.fromJson({'isFontSize': 'large'}).isFontSize, AppFontSize.large);
  });

  test('en and vi have the same keys', () {
    for (final tables in [kitStrings, appStrings]) {
      expect(tables['vi']!.keys.toSet(), tables['en']!.keys.toSet());
    }
  });

  test('menu anchor follows the rotated frame', () {
    const screen = Size(400, 800);
    const r = Rect.fromLTRB(10, 20, 30, 60);
    expect(toRotatedFrame(r, screen, 0), r);
    expect(toRotatedFrame(r, screen, 1), const Rect.fromLTRB(20, 370, 60, 390));
    expect(toRotatedFrame(r, screen, 3), const Rect.fromLTRB(740, 10, 780, 30));
  });

  test('timer format', () {
    expect(formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '01:02:03');
  });
}
