import 'package:app_kit/app_kit.dart';
import 'package:dashcam/dashcam/recording_store.dart';
import 'package:dashcam/dashcam/set_sys.dart';
import 'package:dashcam/features/home/recording_timer.dart';
import 'package:dashcam/strings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('speed limit defaults follow road type and unit', () {
    const highway = SetSys();
    expect(highway.roadType, RoadType.highway);
    expect([highway.speedMax, highway.speedMin], [120, 80]);
    final mph = highway.copyWith(speedUnit: SpeedUnit.mph);
    expect([mph.speedMax, mph.speedMin], [75, 50]);
    final street = highway.copyWith(roadType: RoadType.street);
    expect([street.speedMax, street.speedMin], [80, 0]);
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

  test('SetSys survives a JSON round trip', () {
    const original = SetSys(
      resolution: VideoResolution.k4,
      roadType: RoadType.highway,
      laneRunPattern: '8:4',
      measureCompute: true,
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
    expect(RecordingStore.fileName(DateTime(2026, 12, 24, 0, 26, 5, 7)),
        '20261224_002605_007.mp4');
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
