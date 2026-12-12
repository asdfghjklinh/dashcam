// File: lib/features/dashcam/controllers/controller_dashcam_native.dart

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:dashcam/features/settings/providers/provider_settings.dart';

class ControllerDashcamNative {
  static const MethodChannel _channel = MethodChannel('com.app.dashcam/recorder');

  static double _resolveAlertDistanceMeters(ProviderSettings settings) {
    final value = settings.alertDistanceInCurrentUnit;
    if (settings.speedUnit == SpeedUnitOption.mph) {
      return value * 0.3048;
    }
    return value;
  }

  static Map<String, dynamic> _buildSettingsPayload(ProviderSettings settings) {
    return {
      'videoResolution': settings.videoResolution.key, // '720p', '1080p', '4k'
      'screenOrientation': settings.screenOrientation.key, // 'portrait', 'landscape', 'auto'
      'appName': 'Dashcam',
      'speedUnit': settings.speedUnit.key, // 'kmh', 'mph'
      'frontVehicleDetection': settings.frontVehicleDetection,
      'distanceMeasurement': settings.distanceMeasurement,
      'safetyDistanceAlert': settings.safetyDistanceAlert,
      'alertDistanceMeters': _resolveAlertDistanceMeters(settings),
      'screenAlert': settings.screenAlert,
      'soundAlert': settings.soundAlert,
      'aiDetectionFrequency': settings.aiDetectionFrequency.key,
    };
  }

  /// Khởi tạo camera native iOS và nhận về textureId để render
  static Future<int?> initializeCamera({ProviderSettings? settings}) async {
    try {
      final payload = settings != null ? _buildSettingsPayload(settings) : null;
      return await _channel.invokeMethod<int>('initializeCamera', payload);
    } catch (e) {
      debugPrint('❌ [ControllerDashcamNative] initializeCamera lỗi: $e');
      return null;
    }
  }

  static Future<void> updateSettings(ProviderSettings settings) async {
    try {
      await _channel.invokeMethod('updateSettings', _buildSettingsPayload(settings));
    } on MissingPluginException catch (e, st) {
      debugPrint('❌ [ControllerNative] MissingPluginException: $e\n$st');
    } catch (e, st) {
      debugPrint('❌ [ControllerNative] updateSettings lỗi: $e\n$st');
    }
  }

  /// Bắt đầu ghi hình với đường dẫn file MP4 truyền vào
  static Future<bool> startRecording(String path, {ProviderSettings? settings}) async {
    try {
      final args = <String, dynamic>{
        'path': path,
        if (settings != null) ..._buildSettingsPayload(settings),
      };
      final result = await _channel.invokeMethod<bool>('startRecording', args);
      return result ?? false;
    } catch (e) {
      debugPrint('❌ [ControllerDashcamNative] startRecording lỗi: $e');
      return false;
    }
  }

  /// Dừng ghi hình
  static Future<bool> stopRecording() async {
    try {
      final result = await _channel.invokeMethod<bool>('stopRecording');
      return result ?? false;
    } catch (e) {
      debugPrint('❌ [ControllerDashcamNative] stopRecording lỗi: $e');
      return false;
    }
  }

  /// Giải phóng tài nguyên camera native
  static Future<void> dispose() async {
    try {
      await _channel.invokeMethod('dispose');
    } catch (e) {
      debugPrint('❌ [ControllerDashcamNative] dispose lỗi: $e');
    }
  }
}