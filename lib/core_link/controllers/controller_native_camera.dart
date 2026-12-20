// File: lib/core_link/controllers/controller_native_camera.dart

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:dashcam/app/settings/provider_settings.dart';

class ControllerNativeCamera {
  static const MethodChannel _channel = MethodChannel('com.app.dashcam/recorder');

  static Map<String, dynamic> _buildSettingsPayload(ProviderSettings settings) {
    return {
      'appName': 'Dashcam',
      'orientation': settings.orientation.key, // 'portrait', 'landscape', 'auto'
      'resolution': settings.resolution.key,
      'speedUnit': settings.speedUnit.key, // 'kmh', 'mph'
      'roadType': settings.roadType.key,
      'soundDistanceAlert': settings.soundDistanceAlert,
      'aiDetectCar': settings.aiDetectCar.key,
      'showCarBounding': settings.showCarBounding,
      'boundingLabel': settings.boundingLabel.key,
      'aiDetectLane': settings.aiDetectLane.key,
      'showLaneBounding': settings.showLaneBounding,
      'performanceMode': settings.performanceMode.key,
    };
  }

  /// Khởi tạo camera native iOS và nhận về textureId để render
  static Future<int?> initializeCamera({ProviderSettings? settings}) async {
    try {
      final payload = settings != null ? _buildSettingsPayload(settings) : null;
      return await _channel.invokeMethod<int>('initializeCamera', payload);
    } catch (e) {
      debugPrint('❌ [ControllerNativeCamera] initializeCamera lỗi: $e');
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
      debugPrint('❌ [ControllerNativeCamera] startRecording lỗi: $e');
      return false;
    }
  }

  /// Dừng ghi hình
  static Future<bool> stopRecording() async {
    try {
      final result = await _channel.invokeMethod<bool>('stopRecording');
      return result ?? false;
    } catch (e) {
      debugPrint('❌ [ControllerNativeCamera] stopRecording lỗi: $e');
      return false;
    }
  }

  /// Giải phóng tài nguyên camera native
  static Future<void> dispose() async {
    try {
      await _channel.invokeMethod('dispose');
    } catch (e) {
      debugPrint('❌ [ControllerNativeCamera] dispose lỗi: $e');
    }
  }

  static void listenNativeEvents({
    required void Function(Map<String, dynamic> alert) onSafetyAlert,
    void Function(Map<String, dynamic> status)? onLaneStatus,
  }) {
    _channel.setMethodCallHandler((call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      switch (call.method) {
        case 'onSafetyAlert':
        // args: distance, unit ('m'|'ft'), reason ('distance'|'ttc'), laneConfidence
        // Native chỉ gửi khi soundDistanceAlert bật, xe + làn đều không turnOff và có xe CÙNG LÀN vi phạm.
          onSafetyAlert(args);
          break;
        case 'onLaneStatus':
        // args: enabled, trusted, confidence, minConfidence, source ('hybrid'|'vision'|'visionOneLine'|'trajectory'|'none'),
        //       frequency, modelActive
          onLaneStatus?.call(args);
          break;
      }
    });
  }
}