import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail_platform_interface.dart';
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
  /// The first frames of a recording can be black, so look a little later.
  static const _thumbnailAt = Duration(seconds: 1);

  final _thumbnails = FcNativeVideoThumbnail();

  @override
  Future<VideoInfo?> describe(String path, String thumbnailPath) async {
    final info = await readMp4Info(path);
    if (info == null) return null;
    // Very short clips: take the middle instead.
    final half = info.duration ~/ 2;
    final at = half < _thumbnailAt ? half : _thumbnailAt;
    try {
      final created = await _thumbnails.saveThumbnailToFile(
        srcFile: path,
        destFile: thumbnailPath,
        width: 480,
        height: 480,
        quality: 70,
        at: FcVideoThumbnailTime(at.inMilliseconds, .milliseconds),
      );
      return created ? info : null;
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
      return null;
    }
  }
}
