import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:flutter/foundation.dart';

import 'mp4_info.dart';

export 'mp4_info.dart';

/// Turns a finished video file into what the Gallery shows.
abstract interface class MediaReader {
  /// Reads [path] and writes a JPEG to [thumbnailPath]. null when the file
  /// cannot be read.
  Future<VideoInfo?> describe(String path, String thumbnailPath);
}

class FileMediaReader implements MediaReader {
  final _thumbnails = FcNativeVideoThumbnail();

  @override
  Future<VideoInfo?> describe(String path, String thumbnailPath) async {
    final info = await readMp4Info(path);
    if (info == null) return null;
    try {
      final created = await _thumbnails.saveThumbnailToFile(
        srcFile: path,
        destFile: thumbnailPath,
        width: 480,
        height: 480,
        quality: 70,
      );
      return created ? info : null;
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
      return null;
    }
  }
}
