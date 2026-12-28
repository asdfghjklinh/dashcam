import 'package:dashcam/dashcam/camera_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel(DashcamContract.channel);

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('initializeCam reads preview info', () async {
    messenger.setMockMethodCallHandler(
        channel, (_) async => {'textureId': 3, 'previewWidth': 720, 'previewHeight': 1280});
    final preview = await MethodChannelCameraBridge().initializeCam({});
    expect(preview.textureId, 3);
    expect(preview.aspectRatio, 720 / 1280);
  });

  test('native error codes become DashcamException', () async {
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'PERMISSION_DENIED'));
    await expectLater(
      MethodChannelCameraBridge().initializeCam({}),
      throwsA(isA<DashcamException>()
          .having((e) => e.code, 'code', DashcamErrorCode.permissionDenied)),
    );
  });

  test('pause and resume use the native method names', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    final bridge = MethodChannelCameraBridge();
    await bridge.pausePreview();
    await bridge.resumePreview();
    expect(calls, ['pausePreview', 'resumePreview']);
  });

  test('microphone permission values', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => 'denied');
    expect(await MethodChannelCameraBridge().microphonePermission(),
        MicrophonePermission.denied);
  });

  test('startRecording passes on the locked orientation', () async {
    messenger.setMockMethodCallHandler(
        channel, (_) async => {'hasAudio': true, 'viewOrientation': 'landscapeLeft'});
    final bridge = MethodChannelCameraBridge();
    final next = bridge.events.first;
    expect(await bridge.startRecording('a.mp4'), isTrue);
    expect((await next as ViewOrientationChanged).orientation.name, 'landscapeLeft');
  });

  test('speed alert payload from iOS', () {
    final alert = SpeedAlert.fromMap(
        {'type': 'min', 'speed': 40.0, 'limit': 50.0, 'unit': 'mph', 'soundAlert': true})!;
    expect(alert.kind, SpeedAlertKind.min);
    expect('${alert.speed} / ${alert.limit} ${alert.unit}', '40 / 50 mph');
  });

  test('safety alert payload from iOS', () {
    final alert = SafetyAlert.fromMap(
        {'distance': 12, 'unit': 'm', 'reason': 'ttc', 'laneConfidence': 80});
    expect(alert.reason, AlertReason.ttc);
    expect(alert.distance, 12);
  });
}
