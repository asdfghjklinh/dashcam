import 'dart:io';
import 'dart:typed_data';

/// Duration and audio presence, read straight from the MP4 header.
class VideoInfo {
  const VideoInfo({required this.duration, required this.hasAudio});

  final Duration duration;
  final bool hasAudio;

  Map<String, Object?> toJson() =>
      {'durationMs': duration.inMilliseconds, 'hasAudio': hasAudio};

  static VideoInfo? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final ms = raw['durationMs'];
    if (ms is! num) return null;
    return VideoInfo(
      duration: Duration(milliseconds: ms.toInt()),
      hasAudio: raw['hasAudio'] == true,
    );
  }
}

/// Reads only the `moov` box, so large videos cost almost nothing.
/// null when the file is unfinished or damaged.
Future<VideoInfo?> readMp4Info(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final length = await file.length();
    var offset = 0;
    while (offset + 8 <= length) {
      await file.setPosition(offset);
      final head = ByteData.sublistView(await file.read(16));
      var size = head.getUint32(0);
      var headerSize = 8;
      if (size == 1) {
        size = head.getUint64(8); // 64-bit box size
        headerSize = 16;
      } else if (size == 0) {
        size = length - offset; // runs to the end of the file
      }
      if (size < headerSize || offset + size > length) return null;
      if (_type(head, 4) == 'moov') {
        await file.setPosition(offset + headerSize);
        return _parseMovie(ByteData.sublistView(await file.read(size - headerSize)));
      }
      offset += size;
    }
    return null;
  } on FileSystemException {
    return null;
  } on RangeError {
    return null; // truncated box
  } finally {
    await file?.close();
  }
}

VideoInfo? _parseMovie(ByteData movie) {
  Duration? duration;
  var hasAudio = false;

  void walk(int start, int end) {
    var offset = start;
    while (offset + 8 <= end) {
      final size = movie.getUint32(offset);
      if (size < 8 || offset + size > end) return;
      final body = offset + 8;
      switch (_type(movie, offset + 4)) {
        case 'mvhd':
          final long = movie.getUint8(body) == 1; // version 1 uses 64-bit times
          final scale = movie.getUint32(body + (long ? 20 : 12));
          final units = long ? movie.getUint64(body + 24) : movie.getUint32(body + 16);
          if (scale > 0) duration = Duration(milliseconds: units * 1000 ~/ scale);
        case 'hdlr':
          if (_type(movie, body + 8) == 'soun') hasAudio = true;
        case 'trak' || 'mdia':
          walk(body, offset + size);
      }
      offset += size;
    }
  }

  walk(0, movie.lengthInBytes);
  final found = duration;
  if (found == null || found == Duration.zero) return null;
  return VideoInfo(duration: found, hasAudio: hasAudio);
}

String _type(ByteData data, int offset) =>
    String.fromCharCodes([for (var i = 0; i < 4; i++) data.getUint8(offset + i)]);
