import 'package:app_kit/app_kit.dart';
import 'package:flutter/foundation.dart';

enum DetectLevel with WireByName { turnOff, veryLow, low, medium, high, veryHigh }

enum BoundingLabel with WireByName { turnOff, distance, stopTime, showBoth }

enum RoadType with WireByName { street, highway }

enum PerformanceMode with WireByName { powerSaving, normal, performance }

enum SpeedUnit with WireByName { kmh, mph }

enum DetectScheduleMode with WireByName { staggered, synchronized, natural }

enum VideoResolution implements WireEnum {
  p360('360p'),
  p480('480p'),
  p540('540p'),
  p720('720p'),
  p1080('1080p'),
  p1440('1440p'),
  k4('4k');

  const VideoResolution(this.wire);

  @override
  final String wire;
}

/// Everything native code needs. JSON keys are the channel contract.
@immutable
class SetSys {
  const SetSys({
    this.aiDetectCar = DetectLevel.medium,
    this.showCarBounding = true,
    this.boundingLabel = BoundingLabel.distance,
    this.aiDetectLane = DetectLevel.medium,
    this.showLaneBounding = true,
    this.soundDistanceAlert = true,
    this.roadType = RoadType.street,
    this.resolution = VideoResolution.p720,
    this.performanceMode = PerformanceMode.normal,
    this.speedUnit = SpeedUnit.kmh,
    this.recordAudio = true,
    this.appName = 'Dashcam',
    this.laneRunPattern,
    this.detectScheduleMode = DetectScheduleMode.staggered,
    this.measureCompute,
  });

  factory SetSys.fromJson(Map<String, Object?> json) {
    const d = SetSys();
    final appName = json['appName'];
    final pattern = json['laneRunPattern'];
    final measure = json['measureCompute'];
    return SetSys(
      aiDetectCar: enumFromWire(DetectLevel.values, json['aiDetectCar'], d.aiDetectCar),
      showCarBounding: boolFromJson(json['showCarBounding'], d.showCarBounding),
      boundingLabel: enumFromWire(BoundingLabel.values, json['boundingLabel'], d.boundingLabel),
      aiDetectLane: enumFromWire(DetectLevel.values, json['aiDetectLane'], d.aiDetectLane),
      showLaneBounding: boolFromJson(json['showLaneBounding'], d.showLaneBounding),
      soundDistanceAlert: boolFromJson(json['soundDistanceAlert'], d.soundDistanceAlert),
      roadType: enumFromWire(RoadType.values, json['roadType'], d.roadType),
      resolution: enumFromWire(VideoResolution.values, json['resolution'], d.resolution),
      performanceMode:
          enumFromWire(PerformanceMode.values, json['performanceMode'], d.performanceMode),
      speedUnit: enumFromWire(SpeedUnit.values, json['speedUnit'], d.speedUnit),
      recordAudio: boolFromJson(json['recordAudio'], d.recordAudio),
      appName: appName is String ? appName : d.appName,
      laneRunPattern: pattern is String ? pattern : null,
      detectScheduleMode: enumFromWire(
          DetectScheduleMode.values, json['detectScheduleMode'], d.detectScheduleMode),
      measureCompute: measure is bool ? measure : null,
    );
  }

  // ADAS
  final DetectLevel aiDetectCar;
  final bool showCarBounding;
  final BoundingLabel boundingLabel;
  final DetectLevel aiDetectLane;
  final bool showLaneBounding;
  final bool soundDistanceAlert;
  final RoadType roadType;

  // Recording
  final VideoResolution resolution;
  final PerformanceMode performanceMode;
  final SpeedUnit speedUnit;

  /// Cabin audio. Turned off automatically if the microphone is denied.
  final bool recordAudio;

  // Hidden from the user
  final String appName;
  final String? laneRunPattern;
  final DetectScheduleMode detectScheduleMode;
  final bool? measureCompute;

  Map<String, Object?> toJson() => {
        'aiDetectCar': aiDetectCar.wire,
        'showCarBounding': showCarBounding,
        'boundingLabel': boundingLabel.wire,
        'aiDetectLane': aiDetectLane.wire,
        'showLaneBounding': showLaneBounding,
        'soundDistanceAlert': soundDistanceAlert,
        'roadType': roadType.wire,
        'resolution': resolution.wire,
        'performanceMode': performanceMode.wire,
        'speedUnit': speedUnit.wire,
        'recordAudio': recordAudio,
        'appName': appName,
        // null is sent on purpose: it tells native to clear the override.
        'laneRunPattern': laneRunPattern,
        'detectScheduleMode': detectScheduleMode.wire,
        'measureCompute': measureCompute,
      };

  SetSys copyWith({
    DetectLevel? aiDetectCar,
    bool? showCarBounding,
    BoundingLabel? boundingLabel,
    DetectLevel? aiDetectLane,
    bool? showLaneBounding,
    bool? soundDistanceAlert,
    RoadType? roadType,
    VideoResolution? resolution,
    PerformanceMode? performanceMode,
    SpeedUnit? speedUnit,
    bool? recordAudio,
    String? appName,
    String? Function()? laneRunPattern,
    DetectScheduleMode? detectScheduleMode,
    bool? Function()? measureCompute,
  }) =>
      SetSys(
        aiDetectCar: aiDetectCar ?? this.aiDetectCar,
        showCarBounding: showCarBounding ?? this.showCarBounding,
        boundingLabel: boundingLabel ?? this.boundingLabel,
        aiDetectLane: aiDetectLane ?? this.aiDetectLane,
        showLaneBounding: showLaneBounding ?? this.showLaneBounding,
        soundDistanceAlert: soundDistanceAlert ?? this.soundDistanceAlert,
        roadType: roadType ?? this.roadType,
        resolution: resolution ?? this.resolution,
        performanceMode: performanceMode ?? this.performanceMode,
        speedUnit: speedUnit ?? this.speedUnit,
        recordAudio: recordAudio ?? this.recordAudio,
        appName: appName ?? this.appName,
        laneRunPattern: laneRunPattern != null ? laneRunPattern() : this.laneRunPattern,
        detectScheduleMode: detectScheduleMode ?? this.detectScheduleMode,
        measureCompute: measureCompute != null ? measureCompute() : this.measureCompute,
      );

  static SettingsController<SetSys> controller() => SettingsController<SetSys>(
        storageKey: 'set_sys',
        defaults: const SetSys(),
        fromJson: SetSys.fromJson,
        toJson: (value) => value.toJson(),
      );
}
