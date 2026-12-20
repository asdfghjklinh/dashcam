// File: lib/app/settings/provider_settings.dart

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SortOrder {
  newestFirst('newestFirst', 'NEWEST FIRST'),
  oldestFirst('oldestFirst', 'OLDEST FIRST');

  final String key;
  final String label;
  const SortOrder(this.key, this.label);

  static SortOrder fromKey(String? key) {
    return SortOrder.values.firstWhere(
          (e) => e.key == key,
      orElse: () => SortOrder.newestFirst,
    );
  }
}

enum AppOrientation {
  landscape('landscape', 'Ngang'),
  portrait('portrait', 'Dọc'),
  auto('auto', 'Tự Động');

  final String key;
  final String label;
  const AppOrientation(this.key, this.label);

  static AppOrientation fromKey(String? key) {
    return AppOrientation.values.firstWhere(
          (e) => e.key == key,
      orElse: () => AppOrientation.auto,
    );
  }
}

enum VideoResolution {
  p360('360p', '360p SD'),
  p480('480p', '480p SD'),
  p540('540p', '540p qHD'),
  p720('720p', '720p HD'),
  p1080('1080p', '1080p Full HD'),
  p1440('1440p', '2K QHD'),
  p4k('4k', '4K Ultra HD');

  final String key;
  final String label;
  const VideoResolution(this.key, this.label);

  static VideoResolution fromKey(String? key) {
    return VideoResolution.values.firstWhere(
          (e) => e.key == key,
      orElse: () => VideoResolution.p720,
    );
  }
}

enum SpeedUnit {
  kmh('kmh', 'km/h', 'm'),
  mph('mph', 'mph', 'ft');

  final String key;
  final String label;
  final String distanceUnit;
  const SpeedUnit(this.key, this.label, this.distanceUnit);

  static SpeedUnit fromKey(String? key) {
    return SpeedUnit.values.firstWhere(
          (e) => e.key == key,
      orElse: () => SpeedUnit.kmh,
    );
  }
}

enum RoadType {
  street('street', 'Đường phố'),
  highway('highway', 'Cao tốc');

  final String key;
  final String label;
  const RoadType(this.key, this.label);

  static RoadType fromKey(String? key) {
    return RoadType.values.firstWhere(
          (e) => e.key == key,
      orElse: () => RoadType.street,
    );
  }
}

enum AiDetectCar {
  turnOff('turnOff', 'Tắt', 'Không nhận diện xe phía trước'),
  veryLow('veryLow', 'Rất thấp (5–23%)', 'Tối ưu pin cho chuyến đi dài'),
  low('low', 'Thấp (23–41%)', 'Tần suất nhận diện: Thấp'),
  medium('medium', 'Trung bình (41–59%)', 'Cân bằng pin và độ chính xác'),
  high('high', 'Cao (59–77%)', 'Tần suất nhận diện: Cao'),
  veryHigh('veryHigh', 'Rất cao (77–95%)', 'Tối ưu độ chính xác');

  final String key;
  final String labelShort;
  final String labelLong;

  const AiDetectCar(this.key, this.labelShort, this.labelLong);

  static AiDetectCar fromKey(String? key) {
    return AiDetectCar.values.firstWhere(
          (e) => e.key == key,
      orElse: () => AiDetectCar.veryLow,
    );
  }
}

enum AiDetectLane {
  turnOff('turnOff', 'Tắt', 'Không nhận diện làn đường'),
  veryLow('veryLow', 'Rất thấp (5–23%)', 'Tối ưu pin cho chuyến đi dài'),
  low('low', 'Thấp (23–41%)', 'Tần suất nhận diện: Thấp'),
  medium('medium', 'Trung bình (41–59%)', 'Cân bằng pin và độ chính xác'),
  high('high', 'Cao (59–77%)', 'Tần suất nhận diện: Cao'),
  veryHigh('veryHigh', 'Rất cao (77–95%)', 'Tối ưu độ chính xác');

  final String key;
  final String labelShort;
  final String labelLong;

  const AiDetectLane(this.key, this.labelShort, this.labelLong);

  static AiDetectLane fromKey(String? key) {
    return AiDetectLane.values.firstWhere(
          (e) => e.key == key,
      orElse: () => AiDetectLane.veryLow,
    );
  }
}

enum BoundingLabel {
  turnOff('turnOff', 'Tắt'),
  distance('distance', 'Khoảng cách'),
  stopTime('stopTime', 'Thời gian dừng'),
  showBoth('showBoth', 'Hiển thị cả hai');

  final String key;
  final String label;
  const BoundingLabel(this.key, this.label);

  static BoundingLabel fromKey(String? key) {
    return BoundingLabel.values.firstWhere(
          (e) => e.key == key,
      orElse: () => BoundingLabel.distance,
    );
  }
}

enum PerformanceMode {
  powerSaving('powerSaving', 'Tiết Kiệm Pin'),
  normal('normal', 'Bình Thường'),
  performance('performance', 'Nâng Cao Hiệu Suất');

  final String key;
  final String label;
  const PerformanceMode(this.key, this.label);

  static PerformanceMode fromKey(String? key) {
    return PerformanceMode.values.firstWhere(
          (e) => e.key == key,
      orElse: () => PerformanceMode.normal,
    );
  }
}

class ProviderSettings extends ChangeNotifier {
  SharedPreferences? _prefs;
  
  // Key
  static const _kThumbSize = 'setting_thumbnail_size';
  static const _kSortOrder = 'setting_sort_order';
  static const _kOrientation = 'setting_screen_orientation';
  static const _kResolution = 'setting_video_resolution';
  static const _kSpeedUnit = 'setting_speed_unit';
  static const _kRoadType = 'setting_road_type';
  static const _kSoundDistanceAlert = 'setting_sound_distance_alert';
  static const _kAiDetectCar = 'setting_ai_detect_car';
  static const _kShowCarBounding = 'setting_show_car_bounding';
  static const _kBoundingLabel = 'setting_bounding_label';
  static const _kAiDetectLane = 'setting_ai_detect_lane';
  static const _kShowLaneBounding = 'setting_show_lane_bounding';
  static const _kPerformanceMode = 'setting_Performance_Mode';

  // Constant
  static const double thumbSizeMin = 20.0;
  static const double thumbSizeMax = 180.0;
  static const double thumbSizeStep = 10.0;
  static const double thumbSizeDefault = 100.0;
  
  // Local variable
  double _thumbSize = thumbSizeDefault;
  SortOrder _sortOrder = SortOrder.newestFirst;
  AppOrientation _orientation = AppOrientation.auto;
  VideoResolution _resolution = VideoResolution.p1080;
  SpeedUnit _speedUnit = SpeedUnit.kmh;
  RoadType _roadType = RoadType.street;
  bool _soundDistanceAlert = true;
  AiDetectCar _aiDetectCar = AiDetectCar.veryLow;
  bool _showCarBounding = true;
  BoundingLabel _boundingLabel = BoundingLabel.distance;
  AiDetectLane _aiDetectLane = AiDetectLane.veryLow;
  bool _showLaneBounding = true;
  PerformanceMode _performanceMode = PerformanceMode.normal;

  // Get function
  double get thumbSize => _thumbSize;
  SortOrder get sortOrder => _sortOrder;
  AppOrientation get orientation => _orientation;
  VideoResolution get resolution => _resolution;
  SpeedUnit get speedUnit => _speedUnit;
  RoadType get roadType => _roadType;
  bool get soundDistanceAlert => _soundDistanceAlert;
  AiDetectCar get aiDetectCar => _aiDetectCar;
  bool get showCarBounding => _showCarBounding; // Vẽ khung bao quanh xe
  BoundingLabel get boundingLabel => _boundingLabel;
  AiDetectLane get aiDetectLane => _aiDetectLane;
  bool get showLaneBounding => _showLaneBounding;
  PerformanceMode get performanceMode => _performanceMode;

  Future<void> loadSettings() async {
    _prefs ??= await SharedPreferences.getInstance();
    final prefs = _prefs!;

    _thumbSize = (prefs.getDouble(_kThumbSize) ?? thumbSizeDefault)
        .clamp(thumbSizeMin, thumbSizeMax);
    _sortOrder = SortOrder.fromKey(prefs.getString(_kSortOrder));
    _orientation = AppOrientation.fromKey(prefs.getString(_kOrientation));
    _resolution = VideoResolution.fromKey(prefs.getString(_kResolution));
    _speedUnit = SpeedUnit.fromKey(prefs.getString(_kSpeedUnit));
    _roadType = RoadType.fromKey(prefs.getString(_kRoadType));
    _soundDistanceAlert = prefs.getBool(_kSoundDistanceAlert) ?? true;
    _aiDetectCar = AiDetectCar.fromKey(prefs.getString(_kAiDetectCar));
    _showCarBounding = prefs.getBool(_kShowCarBounding) ?? true;
    _boundingLabel = BoundingLabel.fromKey(prefs.getString(_kBoundingLabel));
    _aiDetectLane = AiDetectLane.fromKey(prefs.getString(_kAiDetectLane));
    _showLaneBounding = prefs.getBool(_kShowLaneBounding) ?? true;
    _performanceMode = PerformanceMode.fromKey(prefs.getString(_kPerformanceMode));

    notifyListeners();
  }

  Future<void> increaseThumbnailSize() async {
    final next = (_thumbSize + thumbSizeStep).clamp(thumbSizeMin, thumbSizeMax);
    await setThumbnailSize(next);
  }
  Future<void> decreaseThumbnailSize() async {
    final next = (_thumbSize - thumbSizeStep).clamp(thumbSizeMin, thumbSizeMax);
    await setThumbnailSize(next);
  }
  Future<void> setThumbnailSize(double size) async {
    _thumbSize = size.clamp(thumbSizeMin, thumbSizeMax);
    notifyListeners();
    await _prefs?.setDouble(_kThumbSize, _thumbSize);
  }

  Future<void> setSortOrder(SortOrder value) async {
    _sortOrder = value;
    notifyListeners();
    await _prefs?.setString(_kSortOrder, value.key);
  }

  Future<void> setScreenOrientation(AppOrientation value) async {
    _orientation = value;
    notifyListeners();
    await _prefs?.setString(_kOrientation, value.key);
  }

  Future<void> setVideoResolution(VideoResolution value) async {
    _resolution = value;
    notifyListeners();
    await _prefs?.setString(_kResolution, value.key);
  }

  Future<void> setSpeedUnit(SpeedUnit value) async {
    _speedUnit = value;
    notifyListeners();
    await _prefs?.setString(_kSpeedUnit, value.key);
  }

  Future<void> setRoadType(RoadType value) async {
    _roadType = value;
    notifyListeners();
    await _prefs?.setString(_kRoadType, value.key);
  }

  Future<void> setSoundDistanceAlert(bool value) async {
    _soundDistanceAlert = value;
    if (value == true) {
      if (_aiDetectCar == AiDetectCar.turnOff) {
        setAiDetectCar(AiDetectCar.veryLow);
      }
      if (_aiDetectLane == AiDetectLane.turnOff) {
        setAiDetectLane(AiDetectLane.veryLow);
      }
    }
    notifyListeners();
    await _prefs?.setBool(_kSoundDistanceAlert, value);
  }

  Future<void> setAiDetectCar(AiDetectCar value) async {
    _aiDetectCar = value;
    if (value == AiDetectCar.turnOff) {
      setSoundDistanceAlert(false);
      setShowCarBounding(false);
      setBoundingLabel(BoundingLabel.turnOff);
    }
    notifyListeners();
    await _prefs?.setString(_kAiDetectCar, value.key);
  }

  Future<void> setShowCarBounding(bool value) async {
    _showCarBounding = value;
    if (value && _aiDetectCar == AiDetectCar.turnOff) {
      setAiDetectCar(AiDetectCar.veryLow);
    }
    notifyListeners();
    await _prefs?.setBool(_kShowCarBounding, value);
  }

  Future<void> setBoundingLabel(BoundingLabel value) async {
    _boundingLabel = value;
    if (value != BoundingLabel.turnOff && _aiDetectCar == AiDetectCar.turnOff) {
      setAiDetectCar(AiDetectCar.veryLow);
    }
    notifyListeners();
    await _prefs?.setString(_kBoundingLabel, value.key);
  }

  Future<void> setAiDetectLane(AiDetectLane value) async {
    _aiDetectLane = value;
    if (value == AiDetectLane.turnOff) {
      setSoundDistanceAlert(false);
      setShowLaneBounding(false);
    }
    notifyListeners();
    await _prefs?.setString(_kAiDetectLane, value.key);
  }

  Future<void> setShowLaneBounding(bool value) async {
    _showLaneBounding = value;
    if (value && _aiDetectLane == AiDetectLane.turnOff) {
      setAiDetectLane(AiDetectLane.veryLow);
    }
    notifyListeners();
    await _prefs?.setBool(_kShowLaneBounding, value);
  }

  Future<void> setPerformanceMode(PerformanceMode value) async {
    _performanceMode = value;
    notifyListeners();
    await _prefs?.setString(_kPerformanceMode, value.key);
  }
}

/// InheritedNotifier giúp truy cập ProviderSettings ở mọi màn hình mà không cần gói ngoài
class SettingsScope extends InheritedNotifier<ProviderSettings> {
  const SettingsScope({
    super.key,
    required ProviderSettings settings,
    required super.child,
  }) : super(notifier: settings);

  static ProviderSettings of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SettingsScope>();
    assert(scope != null, 'Không tìm thấy SettingsScope trong cây widget');
    return scope!.notifier!;
  }
}