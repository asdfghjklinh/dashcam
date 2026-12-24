import 'dart:async';

import 'package:app_kit/app_kit.dart';
import 'package:flutter/services.dart';

/// Names shared with iOS (DashcamContract.swift) and Android. See NATIVE_CONTRACT.md.
abstract final class DashcamContract {
  static const channel = 'dashcam/camera';

  // Dart -> native
  static const initializeCam = 'initializeCam';
  static const applySettings = 'applySettings';
  static const startRecording = 'startRecording';
  static const stopRecording = 'stopRecording';
  static const dispose = 'dispose';
  static const getMicrophonePermission = 'getMicrophonePermission';
  static const requestMicrophonePermission = 'requestMicrophonePermission';
  static const openAppSettings = 'openAppSettings';

  // native -> Dart
  static const onSafetyAlert = 'onSafetyAlert';
  static const onLaneStatus = 'onLaneStatus';
  static const onPreviewChanged = 'onPreviewChanged';
  static const onRecordingStateChanged = 'onRecordingStateChanged';
  static const onError = 'onError';
  static const onViewOrientationChanged = 'onViewOrientationChanged';
}

enum DashcamErrorCode {
  permissionDenied('PERMISSION_DENIED'),
  cameraUnavailable('CAMERA_UNAVAILABLE'),
  notInitialized('NOT_INITIALIZED'),
  badArguments('BAD_ARGUMENTS'),
  alreadyRecording('ALREADY_RECORDING'),
  notRecording('NOT_RECORDING'),
  recordingFailed('RECORDING_FAILED'),

  /// No native implementation on this platform, or a method it lacks.
  notImplemented('NOT_IMPLEMENTED'),
  unknown('UNKNOWN');

  const DashcamErrorCode(this.wire);
  final String wire;

  static DashcamErrorCode fromWire(Object? wire) =>
      values.firstWhere((c) => c.wire == wire, orElse: () => unknown);
}

/// The only error type the bridge throws.
class DashcamException implements Exception {
  const DashcamException(this.code, [this.detail]);

  final DashcamErrorCode code;

  /// Developer-facing text from native; the UI localizes [code] instead.
  final String? detail;

  @override
  String toString() => 'DashcamException(${code.wire}, $detail)';
}

/// Where native renders the preview. Exactly one of [textureId] / [viewType].
/// [width] and [height] describe the picture as shown on a portrait screen.
class PreviewInfo {
  const PreviewInfo({
    required this.width,
    required this.height,
    this.textureId,
    this.viewType,
  });

  factory PreviewInfo.fromMap(Map<Object?, Object?> map) {
    final width = map['previewWidth'];
    final height = map['previewHeight'];
    final textureId = map['textureId'];
    final viewType = map['viewType'];
    if (width is! num || height is! num || width <= 0 || height <= 0 ||
        (textureId is! int && viewType is! String)) {
      throw DashcamException(DashcamErrorCode.unknown, 'Bad preview info: $map');
    }
    return PreviewInfo(
      width: width.toDouble(),
      height: height.toDouble(),
      textureId: textureId is int ? textureId : null,
      viewType: viewType is String ? viewType : null,
    );
  }

  final double width;
  final double height;
  final int? textureId;
  final String? viewType;

  double get aspectRatio => width / height;
}

enum MicrophonePermission {
  granted,

  /// The system dialog can still be shown.
  notDetermined,

  /// Only the system Settings app can change it.
  denied;

  static MicrophonePermission? fromWire(Object? wire) => values.asNameMap()[wire];
}

sealed class CameraEvent {
  const CameraEvent();
}

enum AlertReason { distance, ttc, unknown }

/// A vehicle in the same lane is too close. Native already applies the
/// user's soundDistanceAlert setting before sending this.
final class SafetyAlert extends CameraEvent {
  const SafetyAlert({
    required this.reason,
    this.distance,
    this.unit = 'm',
    this.laneConfidence,
  });

  factory SafetyAlert.fromMap(Map<Object?, Object?> map) => SafetyAlert(
        reason: AlertReason.values.asNameMap()[map['reason']] ?? AlertReason.unknown,
        distance: (map['distance'] as num?)?.toDouble(),
        unit: map['unit'] as String? ?? 'm',
        laneConfidence: (map['laneConfidence'] as num?)?.toInt(),
      );

  final AlertReason reason;
  final double? distance;
  final String unit;
  final int? laneConfidence;
}

final class LaneStatus extends CameraEvent {
  const LaneStatus({
    required this.enabled,
    required this.trusted,
    required this.confidence,
    this.minConfidence,
    this.source,
  });

  factory LaneStatus.fromMap(Map<Object?, Object?> map) => LaneStatus(
        enabled: map['enabled'] == true,
        trusted: map['trusted'] == true,
        confidence: (map['confidence'] as num?)?.toInt() ?? 0,
        minConfidence: (map['minConfidence'] as num?)?.toInt(),
        source: map['source']?.toString(),
      );

  final bool enabled;
  final bool trusted;
  final int confidence;
  final int? minConfidence;
  final String? source;
}

final class PreviewChanged extends CameraEvent {
  const PreviewChanged(this.preview);
  final PreviewInfo preview;
}

/// Sent when native starts/stops by itself (interruption, runtime error).
final class RecordingChanged extends CameraEvent {
  const RecordingChanged(this.isRecording, {this.path});
  final bool isRecording;
  final String? path;
}

/// The orientation native uses for the video overlay; the UI must match it.
/// Native stays silent in portrait mode and while recording (locked).
final class ViewOrientationChanged extends CameraEvent {
  const ViewOrientationChanged(this.orientation);
  final ViewOrientation orientation;
}

/// Reported by initializeCam, so revoking in system Settings is noticed.
final class MicrophonePermissionChanged extends CameraEvent {
  const MicrophonePermissionChanged(this.permission);
  final MicrophonePermission permission;
}

final class CameraFailure extends CameraEvent {
  const CameraFailure(this.error);
  final DashcamException error;
}

abstract interface class CameraBridge {
  Stream<CameraEvent> get events;
  Future<PreviewInfo> initializeCam(Map<String, Object?> settings);
  Future<void> applySettings(Map<String, Object?> settings);

  /// Dart owns the file path. Returns whether sound is being recorded.
  Future<bool> startRecording(String path);
  Future<String> stopRecording();
  Future<void> dispose();

  Future<MicrophonePermission> microphonePermission();
  Future<MicrophonePermission> requestMicrophonePermission();
  Future<void> openAppSettings();
}

class MethodChannelCameraBridge implements CameraBridge {
  MethodChannelCameraBridge() {
    _channel.setMethodCallHandler(_onNativeCall);
  }

  static const _channel = MethodChannel(DashcamContract.channel);
  final _events = StreamController<CameraEvent>.broadcast();

  @override
  Stream<CameraEvent> get events => _events.stream;

  @override
  Future<PreviewInfo> initializeCam(Map<String, Object?> settings) async {
    final result = await _invokeMap(DashcamContract.initializeCam, settings);
    _addOrientation(result['viewOrientation']); // current value, then changes
    final microphone = MicrophonePermission.fromWire(result['microphonePermission']);
    if (microphone != null) _events.add(MicrophonePermissionChanged(microphone));
    return PreviewInfo.fromMap(result);
  }

  @override
  Future<MicrophonePermission> microphonePermission() =>
      _permission(DashcamContract.getMicrophonePermission);

  @override
  Future<MicrophonePermission> requestMicrophonePermission() =>
      _permission(DashcamContract.requestMicrophonePermission);

  @override
  Future<void> openAppSettings() => _invoke(DashcamContract.openAppSettings);

  Future<MicrophonePermission> _permission(String method) async {
    final result = await _invoke(method);
    final permission = MicrophonePermission.fromWire(result);
    if (permission != null) return permission;
    throw DashcamException(DashcamErrorCode.unknown, '$method returned $result');
  }

  void _addOrientation(Object? wire) {
    final orientation = ViewOrientation.values.asNameMap()[wire];
    if (orientation != null) _events.add(ViewOrientationChanged(orientation));
  }

  @override
  Future<void> applySettings(Map<String, Object?> settings) =>
      _invoke(DashcamContract.applySettings, settings);

  @override
  Future<bool> startRecording(String path) async {
    final result = await _invokeMap(DashcamContract.startRecording, {'path': path});
    _addOrientation(result['viewOrientation']); // the value native just locked
    return result['hasAudio'] == true;
  }

  @override
  Future<String> stopRecording() async {
    final path = (await _invokeMap(DashcamContract.stopRecording))['path'];
    if (path is String) return path;
    throw const DashcamException(DashcamErrorCode.unknown, 'stopRecording returned no path');
  }

  @override
  Future<void> dispose() async {
    _channel.setMethodCallHandler(null);
    await _invoke(DashcamContract.dispose);
    await _events.close();
  }

  Future<Object?> _invoke(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on PlatformException catch (e) {
      throw DashcamException(DashcamErrorCode.fromWire(e.code), e.message);
    } on MissingPluginException catch (e) {
      throw DashcamException(DashcamErrorCode.notImplemented, e.message);
    }
  }

  Future<Map<Object?, Object?>> _invokeMap(String method, [Object? arguments]) async {
    final result = await _invoke(method, arguments);
    if (result is Map) return result;
    throw DashcamException(DashcamErrorCode.unknown, '$method returned $result');
  }

  Future<void> _onNativeCall(MethodCall call) async {
    final args = call.arguments;
    final map = args is Map ? args : const <Object?, Object?>{};
    switch (call.method) {
      case DashcamContract.onSafetyAlert:
        _events.add(SafetyAlert.fromMap(map));
      case DashcamContract.onLaneStatus:
        _events.add(LaneStatus.fromMap(map));
      case DashcamContract.onPreviewChanged:
        _events.add(PreviewChanged(PreviewInfo.fromMap(map)));
      case DashcamContract.onRecordingStateChanged:
        _events.add(RecordingChanged(map['isRecording'] == true, path: map['path'] as String?));
      case DashcamContract.onError:
        _events.add(CameraFailure(DashcamException(
          DashcamErrorCode.fromWire(map['code']),
          map['message'] as String?,
        )));
      case DashcamContract.onViewOrientationChanged:
        _addOrientation(map['orientation']);
      // Unknown events are ignored so newer native code stays compatible.
    }
  }
}
