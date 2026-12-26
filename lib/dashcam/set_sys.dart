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
    if (value is! int || value < 0) return null;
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
    this.maxAlertHighway = true,
    this.maxAlertStreet = true,
    this.minAlertHighway = true,
    this.minAlertStreet = false,
    this.speedAlertSmart = true,
    this.customMaxHighway,
    this.customMaxStreet,
    this.customMinHighway,
    this.customMinStreet,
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
    final parsed = SetSys(
      aiDetectCar: enumFromWire(DetectLevel.values, json['aiDetectCar'], d.aiDetectCar),
      showCarBounding: boolFromJson(json['showCarBounding'], d.showCarBounding),
      boundingLabel: enumFromWire(BoundingLabel.values, json['boundingLabel'], d.boundingLabel),
      aiDetectLane: enumFromWire(DetectLevel.values, json['aiDetectLane'], d.aiDetectLane),
      showLaneBounding: boolFromJson(json['showLaneBounding'], d.showLaneBounding),
      soundDistanceAlert: boolFromJson(json['soundDistanceAlert'], d.soundDistanceAlert),
      roadType: enumFromWire(RoadType.values, json['roadType'], d.roadType),
      maxAlertHighway: boolFromJson(json['maxAlertHighway'], d.maxAlertHighway),
      maxAlertStreet: boolFromJson(json['maxAlertStreet'], d.maxAlertStreet),
      minAlertHighway: boolFromJson(json['minAlertHighway'], d.minAlertHighway),
      minAlertStreet: boolFromJson(json['minAlertStreet'], d.minAlertStreet),
      speedAlertSmart: boolFromJson(json['speedAlertSmart'], d.speedAlertSmart),
      customMaxHighway: SpeedLimit.fromJson(json['customMaxHighway']),
      customMaxStreet: SpeedLimit.fromJson(json['customMaxStreet']),
      customMinHighway: SpeedLimit.fromJson(json['customMinHighway']),
      customMinStreet: SpeedLimit.fromJson(json['customMinStreet']),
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
    // Stored data must obey the same rules as the switches.
    return parsed
        ._withCarRules()
        ._withLaneRules();
  }

  // Rules between the ADAS switches. Use these instead of copyWith.

  /// Turning the model off also turns off what draws its results.
  SetSys _withCarRules() => aiDetectCar != DetectLevel.turnOff
      ? this
      : copyWith(
          showCarBounding: false,
          boundingLabel: BoundingLabel.turnOff,
          soundDistanceAlert: false, // needs both models
        );

  SetSys _withLaneRules() => aiDetectLane != DetectLevel.turnOff
      ? this
      : copyWith(showLaneBounding: false, soundDistanceAlert: false);

  /// A feature that needs a model starts it at the lightest level.
  SetSys _needCar() => aiDetectCar != DetectLevel.turnOff
      ? this
      : copyWith(aiDetectCar: DetectLevel.veryLow);

  SetSys _needLane() => aiDetectLane != DetectLevel.turnOff
      ? this
      : copyWith(aiDetectLane: DetectLevel.veryLow);

  SetSys withDetectCar(DetectLevel level) => copyWith(aiDetectCar: level)._withCarRules();

  SetSys withCarBounding(bool on) =>
      (on ? _needCar() : this).copyWith(showCarBounding: on);

  SetSys withBoundingLabel(BoundingLabel label) =>
      (label == BoundingLabel.turnOff ? this : _needCar()).copyWith(boundingLabel: label);

  SetSys withDetectLane(DetectLevel level) => copyWith(aiDetectLane: level)._withLaneRules();

  SetSys withLaneBounding(bool on) =>
      (on ? _needLane() : this).copyWith(showLaneBounding: on);

  /// Turning the sound off leaves both models as they are.
  SetSys withDistanceSound(bool on) =>
      (on ? _needCar()._needLane() : this).copyWith(soundDistanceAlert: on);

  // ADAS
  final DetectLevel aiDetectCar;
  final bool showCarBounding;
  final BoundingLabel boundingLabel;
  final DetectLevel aiDetectLane;
  final bool showLaneBounding;
  final bool soundDistanceAlert;
  final RoadType roadType;

  // Speed alerts, kept per road type. A null custom limit means "default".
  final bool maxAlertHighway;
  final bool maxAlertStreet;
  final bool minAlertHighway;
  final bool minAlertStreet;
  final SpeedLimit? customMaxHighway;
  final SpeedLimit? customMaxStreet;
  final SpeedLimit? customMinHighway;
  final SpeedLimit? customMinStreet;

  /// Native skips alerts while setting off and avoids repeating them.
  final bool speedAlertSmart;

  static const maxSpeedInput = 300;

  bool get isHighway => roadType == RoadType.highway;
  bool get maxAlertOn => isHighway ? maxAlertHighway : maxAlertStreet;
  bool get minAlertOn => isHighway ? minAlertHighway : minAlertStreet;
  bool get speedAlert => maxAlertOn || minAlertOn;

  int get defaultSpeedMax => _pick(isHighway ? 120 : 80, isHighway ? 75 : 50);
  int get defaultSpeedMin => isHighway ? _pick(80, 50) : 0;

  /// Limits in [speedUnit] for the current road type; native gets these.
  /// 0 means no warning, either typed or because the switch is off.
  int get speedMax => !maxAlertOn
      ? 0
      : (isHighway ? customMaxHighway : customMaxStreet)?.inUnit(speedUnit) ?? defaultSpeedMax;

  /// Never above an active maximum, even after unit rounding.
  int get speedMin {
    if (!minAlertOn) return 0;
    final wanted = (isHighway ? customMinHighway : customMinStreet)?.inUnit(speedUnit) ??
        defaultSpeedMin;
    final top = speedMax;
    return top > 0 && wanted > top ? top : wanted;
  }

  int _pick(int kmh, int mph) => speedUnit == SpeedUnit.kmh ? kmh : mph;

  SetSys withMaxAlert(bool on) =>
      isHighway ? copyWith(maxAlertHighway: on) : copyWith(maxAlertStreet: on);

  SetSys withMinAlert(bool on) =>
      isHighway ? copyWith(minAlertHighway: on) : copyWith(minAlertStreet: on);

  /// Stores a maximum for the current road type; null restores the default.
  SetSys withSpeedMax(int? value) {
    final limit = value == null ? null : SpeedLimit(value, speedUnit);
    return isHighway
        ? copyWith(customMaxHighway: () => limit)
        : copyWith(customMaxStreet: () => limit);
  }

  SetSys withSpeedMin(int? value) {
    final limit = value == null ? null : SpeedLimit(value, speedUnit);
    return isHighway
        ? copyWith(customMinHighway: () => limit)
        : copyWith(customMinStreet: () => limit);
  }

  /// The - and + buttons. A maximum cannot go below the minimum.
  SetSys stepSpeedMax(int delta) {
    var next = (speedMax + delta).clamp(0, maxSpeedInput);
    final floor = speedMin;
    if (next < floor) next = floor; // also jumps from 0 up to the minimum
    return next == speedMax ? this : withSpeedMax(next);
  }

  SetSys stepSpeedMin(int delta) {
    final ceiling = speedMax > 0 ? speedMax : maxSpeedInput;
    final next = (speedMin + delta).clamp(0, ceiling);
    return next == speedMin ? this : withSpeedMin(next);
  }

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

  /// What native needs, and only that.
  Map<String, Object?> toNativeJson() => {
        'aiDetectCar': aiDetectCar.wire,
        'showCarBounding': showCarBounding,
        'boundingLabel': boundingLabel.wire,
        'aiDetectLane': aiDetectLane.wire,
        'showLaneBounding': showLaneBounding,
        'soundDistanceAlert': soundDistanceAlert,
        'roadType': roadType.wire,
        'speedAlert': speedAlert, // either switch of this road type
        'speedAlertSmart': speedAlertSmart,
        'speedMax': speedMax,
        'speedMin': speedMin,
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

  /// What is saved on the device: the native fields plus Dart's own memory
  /// of the speed switches and typed limits.
  Map<String, Object?> toJson() => {
        ...toNativeJson(),
        'maxAlertHighway': maxAlertHighway,
        'maxAlertStreet': maxAlertStreet,
        'minAlertHighway': minAlertHighway,
        'minAlertStreet': minAlertStreet,
        'customMaxHighway': customMaxHighway?.toJson(),
        'customMaxStreet': customMaxStreet?.toJson(),
        'customMinHighway': customMinHighway?.toJson(),
        'customMinStreet': customMinStreet?.toJson(),
      };

  SetSys copyWith({
    DetectLevel? aiDetectCar,
    bool? showCarBounding,
    BoundingLabel? boundingLabel,
    DetectLevel? aiDetectLane,
    bool? showLaneBounding,
    bool? soundDistanceAlert,
    RoadType? roadType,
    bool? maxAlertHighway,
    bool? maxAlertStreet,
    bool? minAlertHighway,
    bool? minAlertStreet,
    bool? speedAlertSmart,
    SpeedLimit? Function()? customMaxHighway,
    SpeedLimit? Function()? customMaxStreet,
    SpeedLimit? Function()? customMinHighway,
    SpeedLimit? Function()? customMinStreet,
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
        maxAlertHighway: maxAlertHighway ?? this.maxAlertHighway,
        maxAlertStreet: maxAlertStreet ?? this.maxAlertStreet,
        minAlertHighway: minAlertHighway ?? this.minAlertHighway,
        minAlertStreet: minAlertStreet ?? this.minAlertStreet,
        speedAlertSmart: speedAlertSmart ?? this.speedAlertSmart,
        customMaxHighway:
            customMaxHighway != null ? customMaxHighway() : this.customMaxHighway,
        customMaxStreet: customMaxStreet != null ? customMaxStreet() : this.customMaxStreet,
        customMinHighway:
            customMinHighway != null ? customMinHighway() : this.customMinHighway,
        customMinStreet: customMinStreet != null ? customMinStreet() : this.customMinStreet,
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
