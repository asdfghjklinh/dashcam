// File: lib/features/dashcam/controllers/controller_dashcam_native.dart

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

class ControllerDashcamNative {
  static const MethodChannel _channel = MethodChannel('com.app.dashcam/recorder');

  /// Khởi tạo camera native iOS và nhận về textureId để render
  static Future<int?> initializeCamera() async {
    try {
      final int? textureId = await _channel.invokeMethod<int>('initializeCamera');
      return textureId;
    } on PlatformException catch (e) {
      debugPrint("❌ [NativeController] Lỗi initializeCamera: ${e.message}");
      return null;
    }
  }

  /// Bắt đầu ghi hình với đường dẫn file MP4 truyền vào
  static Future<bool> startRecording(String filePath) async {
    try {
      final bool? success = await _channel.invokeMethod<bool>('startRecording', {
        'path': filePath,
      });
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint("❌ [NativeController] Lỗi startRecording: ${e.message}");
      return false;
    }
  }

  /// Dừng ghi hình
  static Future<bool> stopRecording() async {
    try {
      final bool? success = await _channel.invokeMethod<bool>('stopRecording');
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint("❌ [NativeController] Lỗi stopRecording: ${e.message}");
      return false;
    }
  }

  /// Giải phóng tài nguyên camera native
  static Future<void> dispose() async {
    try {
      await _channel.invokeMethod('dispose');
    } on PlatformException catch (e) {
      debugPrint("❌ [NativeController] Lỗi dispose: ${e.message}");
    }
  }
}