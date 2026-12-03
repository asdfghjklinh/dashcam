// File: lib/features/dashcam/presentation/services/thumbnail_service.dart

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get_thumbnail_video/video_thumbnail.dart';
import 'package:get_thumbnail_video/index.dart';

class ThumbnailService {
  /// Lấy đường dẫn file Thumbnail. Nếu chưa có thì tự động tạo mới và lưu lại.
  static Future<File?> getOrCreateThumbnail(File videoFile) async {
    try {
      final videoPath = videoFile.path;
      // Đặt tên file thumbnail giống tên video nhưng đổi đuôi thành .jpg
      final thumbPath = videoPath.replaceAll(RegExp(r'\.mp4$'), '.jpg');
      final thumbFile = File(thumbPath);

      // 1. Nếu ảnh Thumbnail tĩnh đã tồn tại -> Trả về luôn
      if (await thumbFile.exists()) {
        return thumbFile;
      }

      // 2. Nếu chưa có -> Trích xuất frame đầu tiên của video (Cập nhật XFile?)
      final XFile? generatedXFile = await VideoThumbnail.thumbnailFile(
        video: videoPath,
        thumbnailPath: thumbPath,
        imageFormat: ImageFormat.JPEG,
        maxHeight: 150, // Giới hạn kích thước thumbnail nhỏ gọn
        quality: 65,    // Chất lượng 65% để tối ưu dung lượng file
      );

      // Lấy path từ XFile
      if (generatedXFile != null && generatedXFile.path.isNotEmpty) {
        return File(generatedXFile.path);
      }
    } catch (e) {
      debugPrint("Lỗi tạo thumbnail: $e");
    }
    return null;
  }

  /// Hàm hỗ trợ Xóa Video cùng với Thumbnail đi kèm
  static Future<void> deleteVideoWithThumbnail(File videoFile) async {
    try {
      final thumbPath = videoFile.path.replaceAll(RegExp(r'\.mp4$'), '.jpg');
      final thumbFile = File(thumbPath);

      if (await videoFile.exists()) {
        await videoFile.delete();
      }
      if (await thumbFile.exists()) {
        await thumbFile.delete();
      }
    } catch (e) {
      debugPrint("Lỗi khi xóa video hoặc thumbnail: $e");
    }
  }
}