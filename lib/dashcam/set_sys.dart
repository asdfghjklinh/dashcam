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

/// A speed the user typed, remembered with its unit so that switching
/// units and back does not drift.
@immutable
class SpeedLimit {
  const SpeedLimit(this.value, this.unit);

  static SpeedLimit? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final value = raw['value'];
    if (value is! int) return null;
    return SpeedLimit(value, enumFromWire(SpeedUnit.values, raw['unit'], SpeedUnit.kmh));
  }

  static const _kmPerMile = 1.609344;

  final int value;
  final SpeedUnit unit;

  /// In [target], rounded to 5 when converted (120 km/h -> 75 mph).
  int inUnit(SpeedUnit target) {
    if (target == unit) return value;
    final converted = unit == SpeedUnit.kmh ? value / _kmPerMile : value * _kmPerMile;
    return (converted / 5).round() * 5;
  }

  Map<String, Object?> toJson() => {'value': value, 'unit': unit.wire};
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
    this.roadType = RoadType.highway,
    this.speedAlert = false,
    this.customMaxHighway,
    this.customMaxStreet,
    this.customMinHighway,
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
      speedAlert: boolFromJson(json['speedAlert'], d.speedAlert),
      customMaxHighway: SpeedLimit.fromJson(json['customMaxHighway']),
      customMaxStreet: SpeedLimit.fromJson(json['customMaxStreet']),
      customMinHighway: SpeedLimit.fromJson(json['customMinHighway']),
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

  // Speed alert. A null custom limit means "use the default".
  final bool speedAlert;
  final SpeedLimit? customMaxHighway;
  final SpeedLimit? customMaxStreet;
  final SpeedLimit? customMinHighway;

  bool get isHighway => roadType == RoadType.highway;

  /// Limits in [speedUnit] for the current road type; native gets these.
  int get speedMax =>
      (isHighway ? customMaxHighway : customMaxStreet)?.inUnit(speedUnit) ??
      _pick(isHighway ? 120 : 80, isHighway ? 75 : 50);

  /// 0 (streets) tells native not to raise the minimum speed alert.
  int get speedMin => isHighway
      ? customMinHighway?.inUnit(speedUnit) ?? _pick(80, 50)
      : 0;

  int _pick(int kmh, int mph) => speedUnit == SpeedUnit.kmh ? kmh : mph;

  /// Stores a maximum for the current road type; null restores the default.
  SetSys withSpeedMax(int? value) {
    final limit = value == null ? null : SpeedLimit(value, speedUnit);
    return isHighway
        ? copyWith(customMaxHighway: () => limit)
        : copyWith(customMaxStreet: () => limit);
  }

  /// Only highways have a minimum.
  SetSys withSpeedMin(int? value) => !isHighway
      ? this
      : copyWith(
          customMinHighway: () => value == null ? null : SpeedLimit(value, speedUnit));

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
        'speedAlert': speedAlert,
        'speedMax': speedMax,
        'speedMin': speedMin,
        // Stored for Dart; native ignores them.
        'customMaxHighway': customMaxHighway?.toJson(),
        'customMaxStreet': customMaxStreet?.toJson(),
        'customMinHighway': customMinHighway?.toJson(),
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
    bool? speedAlert,
    SpeedLimit? Function()? customMaxHighway,
    SpeedLimit? Function()? customMaxStreet,
    SpeedLimit? Function()? customMinHighway,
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
        speedAlert: speedAlert ?? this.speedAlert,
        customMaxHighway:
            customMaxHighway != null ? customMaxHighway() : this.customMaxHighway,
        customMaxStreet: customMaxStreet != null ? customMaxStreet() : this.customMaxStreet,
        customMinHighway:
            customMinHighway != null ? customMinHighway() : this.customMinHighway,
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
