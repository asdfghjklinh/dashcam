// File: lib/app/settings/provider_settings.dart

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sensors_plus/sensors_plus.dart';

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

enum AppScreenOrientation {
  landscape('landscape', 'Ngang'),
  portrait('portrait', 'Dọc'),
  auto('auto', 'Tự Động');

  final String key;
  final String label;
  const AppScreenOrientation(this.key, this.label);

  static AppScreenOrientation fromKey(String? key) {
    return AppScreenOrientation.values.firstWhere(
          (e) => e.key == key,
      orElse: () => AppScreenOrientation.auto,
    );
  }
}

enum VideoResolutionOption {
  p360('360p', '360p SD'),
  p480('480p', '480p SD'),
  p540('540p', '540p qHD'),
  p720('720p', '720p HD'),
  p1080('1080p', '1080p Full HD'),
  p1440('1440p', '2K QHD'),
  p4k('4k', '4K Ultra HD');

  final String key;
  final String label;
  const VideoResolutionOption(this.key, this.label);

  static VideoResolutionOption fromKey(String? key) {
    return VideoResolutionOption.values.firstWhere(
          (e) => e.key == key,
      orElse: () => VideoResolutionOption.p720,
    );
  }
}

enum SpeedUnitOption {
  kmh('kmh', 'km/h', 'm'),
  mph('mph', 'mph', 'ft');

  final String key;
  final String label;
  final String distanceUnit;
  const SpeedUnitOption(this.key, this.label, this.distanceUnit);

  static SpeedUnitOption fromKey(String? key) {
    return SpeedUnitOption.values.firstWhere(
          (e) => e.key == key,
      orElse: () => SpeedUnitOption.kmh,
    );
  }
}

enum AiDetectionFrequencyOption {
  veryLow('very_low', 'Rất thấp (5–10%)', 12),
  low('low', 'Thấp (20–25%)', 5),
  medium('medium', 'Trung bình (45–55%)', 2),
  high('high', 'Cao (75%)', 4),
  veryHigh('very_high', 'Rất cao (95–100%)', 1);

  final String key;
  final String label;
  final int stride;

  const AiDetectionFrequencyOption(this.key, this.label, this.stride);

  static AiDetectionFrequencyOption fromKey(String? key) {
    return AiDetectionFrequencyOption.values.firstWhere(
          (e) => e.key == key,
      orElse: () => AiDetectionFrequencyOption.veryLow,
    );
  }
}

enum RoadTypeOption {
  street('street', 'Đường phố'),
  highway('highway', 'Cao tốc');

  final String key;
  final String label;
  const RoadTypeOption(this.key, this.label);

  static RoadTypeOption fromKey(String? key) {
    return RoadTypeOption.values.firstWhere(
          (e) => e.key == key,
      orElse: () => RoadTypeOption.street,
    );
  }
}

class ProviderSettings extends ChangeNotifier {
  static const _kOrientation = 'setting_screen_orientation';
  static const _kResolution = 'setting_video_resolution';
  static const _kSpeedUnit = 'setting_speed_unit';
  static const _kFrontVehicleDetection = 'setting_front_vehicle_detection';
  static const _kDistanceMeasurement = 'setting_distance_measurement';
  static const _kSafetyDistanceAlert = 'setting_safety_distance_alert';
  static const _kAlertDistanceMeters = 'setting_alert_distance_meters';
  static const _kScreenAlert = 'setting_screen_alert';
  static const _kSoundAlert = 'setting_sound_alert';
  static const _kThumbnailSize = 'setting_thumbnail_size';
  static const _kSortOrder = 'setting_sort_order';
  static const _kAiDetectionFrequency = 'setting_ai_detection_frequency';
  static const _kRoadType = 'setting_road_type';

  static const double minThumbnailSize = 20.0;
  static const double maxThumbnailSize = 180.0;
  static const double thumbnailStep = 10.0;
  static const double defaultThumbnailSize = 100.0;

  static const double _metersToFeet = 3.28084;

  SharedPreferences? _prefs;

  AppScreenOrientation _screenOrientation = AppScreenOrientation.auto;
  VideoResolutionOption _videoResolution = VideoResolutionOption.p1080;
  SpeedUnitOption _speedUnit = SpeedUnitOption.kmh;
  bool _frontVehicleDetection = true;
  bool _distanceMeasurement = true;
  bool _safetyDistanceAlert = true;

  /// Lưu nội bộ theo đơn vị mét để đồng nhất khi đổi giữa km/h và mph
  double _alertDistanceMeters = 15.0;
  bool _screenAlert = true;
  bool _soundAlert = true;
  double _thumbnailSize = defaultThumbnailSize;
  SortOrder _sortOrder = SortOrder.newestFirst;
  AiDetectionFrequencyOption _aiDetectionFrequency = AiDetectionFrequencyOption.veryLow;
  RoadTypeOption _roadType = RoadTypeOption.street;

  AppScreenOrientation get screenOrientation => _screenOrientation;
  VideoResolutionOption get videoResolution => _videoResolution;
  SpeedUnitOption get speedUnit => _speedUnit;
  bool get frontVehicleDetection => _frontVehicleDetection;
  bool get distanceMeasurement => _distanceMeasurement;
  bool get safetyDistanceAlert => _safetyDistanceAlert;
  bool get screenAlert => _screenAlert;
  bool get soundAlert => _soundAlert;
  double get thumbnailSize => _thumbnailSize;
  SortOrder get sortOrder => _sortOrder;
  AiDetectionFrequencyOption get aiDetectionFrequency => _aiDetectionFrequency;
  RoadTypeOption get roadType => _roadType;

  /// Hướng thô từ cảm biến: 0 = Dọc đúng, 1 = Ngang trái, 2 = Dọc ngược, 3 = Ngang phải
  int? detectRawQuarterTurns(AccelerometerEvent event) {
    if (event.x > 6.0) return 1;
    if (event.x < -6.0) return 3;
    if (event.y > 6.0) return 0;
    if (event.y < -6.0) return 2;
    return null;
  }

  /// Xác định `quarterTurns` mới cần vẽ lại. Trả về `null` nếu KHÔNG cần vẽ lại.
  int? nextQuarterTurnsForOrientation({
    required AppScreenOrientation orientation,
    required int currentTurns,
    required int? rawTurns,
  }) {
    if (rawTurns == null) return null;

    switch (orientation) {
      case AppScreenOrientation.portrait:
      // Luôn giữ Dọc đúng (0), không vẽ lại theo cảm biến
        return currentTurns == 0 ? null : 0;

      case AppScreenOrientation.landscape:
      // Chỉ quan tâm Ngang trái (1) <-> Ngang phải (3), bỏ qua Dọc (0) & Dọc ngược (2)
        if (rawTurns == 1 || rawTurns == 3) {
          return rawTurns != currentTurns ? rawTurns : null;
        }
        return null;

      case AppScreenOrientation.auto:
      // 3 hướng: Ngang trái (1), Dọc đúng (0), Ngang phải (3)
        if (rawTurns == 0 || rawTurns == 1 || rawTurns == 3) {
          return rawTurns != currentTurns ? rawTurns : null;
        }
        return null;
    }
  }

  /// Giá trị khoảng cách cảnh báo hiển thị theo đơn vị tốc độ (m nếu km/h, ft nếu mph)
  double get alertDistanceInCurrentUnit {
    if (_speedUnit == SpeedUnitOption.mph) {
      return double.parse((_alertDistanceMeters * _metersToFeet).toStringAsFixed(0));
    }
    return double.parse(_alertDistanceMeters.toStringAsFixed(0));
  }

  String get distanceUnitLabel => _speedUnit.distanceUnit;

  double get minAlertDistanceInCurrentUnit =>
      _speedUnit == SpeedUnitOption.mph ? 15.0 : 5.0;

  double get maxAlertDistanceInCurrentUnit =>
      _speedUnit == SpeedUnitOption.mph ? 300.0 : 100.0;

  Future<void> loadSettings() async {
    _prefs ??= await SharedPreferences.getInstance();
    final prefs = _prefs!;

    _screenOrientation = AppScreenOrientation.fromKey(prefs.getString(_kOrientation));
    _videoResolution = VideoResolutionOption.fromKey(prefs.getString(_kResolution));
    _speedUnit = SpeedUnitOption.fromKey(prefs.getString(_kSpeedUnit));
    _frontVehicleDetection = prefs.getBool(_kFrontVehicleDetection) ?? true;
    _distanceMeasurement = prefs.getBool(_kDistanceMeasurement) ?? true;
    _safetyDistanceAlert = prefs.getBool(_kSafetyDistanceAlert) ?? true;
    _alertDistanceMeters = prefs.getDouble(_kAlertDistanceMeters) ?? 15.0;
    _screenAlert = prefs.getBool(_kScreenAlert) ?? true;
    _soundAlert = prefs.getBool(_kSoundAlert) ?? true;
    _thumbnailSize = (prefs.getDouble(_kThumbnailSize) ?? defaultThumbnailSize)
        .clamp(minThumbnailSize, maxThumbnailSize);
    _sortOrder = SortOrder.fromKey(prefs.getString(_kSortOrder));
    _aiDetectionFrequency =
        AiDetectionFrequencyOption.fromKey(prefs.getString(_kAiDetectionFrequency));
    _roadType = RoadTypeOption.fromKey(prefs.getString(_kRoadType));

    notifyListeners();
  }

  Future<void> setScreenOrientation(AppScreenOrientation value) async {
    _screenOrientation = value;
    notifyListeners();
    await _prefs?.setString(_kOrientation, value.key);
  }

  Future<void> setVideoResolution(VideoResolutionOption value) async {
    _videoResolution = value;
    notifyListeners();
    await _prefs?.setString(_kResolution, value.key);
  }

  Future<void> setSpeedUnit(SpeedUnitOption value) async {
    _speedUnit = value;
    notifyListeners();
    await _prefs?.setString(_kSpeedUnit, value.key);
  }

  Future<void> setFrontVehicleDetection(bool value) async {
    _frontVehicleDetection = value;
    if (!value) {
      _distanceMeasurement = false;
      _safetyDistanceAlert = false;
      await _prefs?.setBool(_kDistanceMeasurement, false);
      await _prefs?.setBool(_kSafetyDistanceAlert, false);
    }
    notifyListeners();
    await _prefs?.setBool(_kFrontVehicleDetection, value);
  }

  Future<void> setDistanceMeasurement(bool value) async {
    _distanceMeasurement = value;
    if (value && !_frontVehicleDetection) {
      _frontVehicleDetection = true;
      await _prefs?.setBool(_kFrontVehicleDetection, true);
    }
    if (!value) {
      _safetyDistanceAlert = false;
      await _prefs?.setBool(_kSafetyDistanceAlert, false);
    }
    notifyListeners();
    await _prefs?.setBool(_kDistanceMeasurement, value);
  }

  Future<void> setSafetyDistanceAlert(bool value) async {
    _safetyDistanceAlert = value;
    if (value) {
      if (!_frontVehicleDetection) {
        _frontVehicleDetection = true;
        await _prefs?.setBool(_kFrontVehicleDetection, true);
      }
      if (!_distanceMeasurement) {
        _distanceMeasurement = true;
        await _prefs?.setBool(_kDistanceMeasurement, true);
      }
    }
    notifyListeners();
    await _prefs?.setBool(_kSafetyDistanceAlert, value);
  }

  Future<void> setAlertDistanceInCurrentUnit(double value) async {
    if (_speedUnit == SpeedUnitOption.mph) {
      _alertDistanceMeters = value / _metersToFeet;
    } else {
      _alertDistanceMeters = value;
    }
    notifyListeners();
    await _prefs?.setDouble(_kAlertDistanceMeters, _alertDistanceMeters);
  }

  Future<void> setScreenAlert(bool value) async {
    _screenAlert = value;
    notifyListeners();
    await _prefs?.setBool(_kScreenAlert, value);
  }

  Future<void> setSoundAlert(bool value) async {
    _soundAlert = value;
    notifyListeners();
    await _prefs?.setBool(_kSoundAlert, value);
  }

  Future<void> increaseThumbnailSize() async {
    final next = (_thumbnailSize + thumbnailStep).clamp(minThumbnailSize, maxThumbnailSize);
    await setThumbnailSize(next);
  }

  Future<void> decreaseThumbnailSize() async {
    final next = (_thumbnailSize - thumbnailStep).clamp(minThumbnailSize, maxThumbnailSize);
    await setThumbnailSize(next);
  }

  Future<void> setThumbnailSize(double size) async {
    _thumbnailSize = size.clamp(minThumbnailSize, maxThumbnailSize);
    notifyListeners();
    await _prefs?.setDouble(_kThumbnailSize, _thumbnailSize);
  }

  Future<void> setGallerySortOrder(SortOrder value) async {
    _sortOrder = value;
    notifyListeners();
    await _prefs?.setString(_kSortOrder, value.key);
  }

  Future<void> setAiDetectionFrequency(AiDetectionFrequencyOption value) async {
    _aiDetectionFrequency = value;
    notifyListeners();
    await _prefs?.setString(_kAiDetectionFrequency, value.key);
  }

  Future<void> setRoadType(RoadTypeOption value) async {
    _roadType = value;
    notifyListeners();
    await _prefs?.setString(_kRoadType, value.key);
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