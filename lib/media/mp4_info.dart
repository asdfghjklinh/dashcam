import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Duration, audio presence, picture size and frame rate, read straight from the file structure.
/// Works for MP4 and QuickTime (.mov), including fragmented files.
class VideoInfo {
  const VideoInfo({
    required this.duration,
    required this.hasAudio,
    this.width,
    this.height,
    this.frameRate,
  });

  final Duration duration;
  final bool hasAudio;

  /// As stored in the file. null when unknown.
  final int? width;
  final int? height;

  /// Average frames per second actually written.
  final double? frameRate;

  Map<String, Object?> toJson() => {
        'durationMs': duration.inMilliseconds,
        'hasAudio': hasAudio,
        'width': width,
        'height': height,
        'frameRate': frameRate,
      };

  static VideoInfo? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final ms = raw['durationMs'];
    if (ms is! num) return null;
    return VideoInfo(
      duration: Duration(milliseconds: ms.toInt()),
      hasAudio: raw['hasAudio'] == true,
      width: (raw['width'] as num?)?.toInt(),
      height: (raw['height'] as num?)?.toInt(),
      frameRate: (raw['frameRate'] as num?)?.toDouble(),
    );
  }
}

class _Track {
  int id = 0;
  int scale = 0;

  /// Time units covered so far: the header first, then each fragment.
  int end = 0;
  int defaultSampleDuration = 0;

  bool isVideo = false;
  int width = 0;
  int height = 0;
  int samples = 0;
}

class _Movie {
  double headerSeconds = 0;
  bool hasAudio = false;
  final tracks = <int, _Track>{};
}

/// Reads only the `moov` and `moof` boxes, so large videos cost little.
/// null when the file is unreadable. A recording cut off by a crash still
/// gives the length of what was written.
Future<VideoInfo?> readMp4Info(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final length = await file.length();
    _Movie? movie;
    // A fragment counts once the data after its header is known to be whole.
    ByteData? pending;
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
      // A cut-off last box: keep what was read before it.
      if (size < headerSize || offset + size > length) break;

      if (pending != null) {
        _parseFragment(pending, movie!);
        pending = null;
      }
      final type = _type(head, 4);
      if (type == 'moov' || (type == 'moof' && movie != null)) {
        await file.setPosition(offset + headerSize);
        final body = ByteData.sublistView(await file.read(size - headerSize));
        if (type == 'moov') {
          movie = _parseMovie(body);
        } else {
          pending = body;
        }
      }
      offset += size;
    }
    // The file ends exactly after a fragment header.
    if (pending != null && offset == length) _parseFragment(pending, movie!);
    return movie == null ? null : _result(movie);
  } on FileSystemException {
    return null;
  } on RangeError {
    return null; // damaged box
  } finally {
    await file?.close();
  }
}

VideoInfo? _result(_Movie movie) {
  var seconds = movie.headerSeconds;
  for (final track in movie.tracks.values) {
    if (track.scale > 0) seconds = math.max(seconds, track.end / track.scale);
  }
  if (seconds <= 0) return null;
  final video = movie.tracks.values.where((t) => t.isVideo).firstOrNull;
  return VideoInfo(
    duration: Duration(milliseconds: (seconds * 1000).floor()),
    hasAudio: movie.hasAudio,
    width: video == null || video.width == 0 ? null : video.width,
    height: video == null || video.height == 0 ? null : video.height,
    frameRate: video == null || video.samples == 0 || video.scale == 0 || video.end == 0
        ? null
        : video.samples * video.scale / video.end,
  );
}

/// Calls [visit] for each box between [start] and [end].
void _boxes(ByteData data, int start, int end,
    void Function(String type, int body, int boxEnd) visit) {
  var offset = start;
  while (offset + 8 <= end) {
    final size = data.getUint32(offset);
    if (size < 8 || offset + size > end) return;
    visit(_type(data, offset + 4), offset + 8, offset + size);
    offset += size;
  }
}

_Movie _parseMovie(ByteData data) {
  final movie = _Movie();
  final defaults = <int, int>{};

  _boxes(data, 0, data.lengthInBytes, (type, body, end) {
    switch (type) {
      case 'mvhd':
        final (scale, units) = _times(data, body);
        if (scale > 0) movie.headerSeconds = units / scale;
      case 'trak':
        final track = _Track();
        _boxes(data, body, end, (type, body, end) {
          if (type == 'tkhd') {
            final long = data.getUint8(body) == 1;
            track.id = data.getUint32(body + (long ? 20 : 12));
            // 16.16 fixed point, so the upper half is the whole number.
            if (end - body >= (long ? 96 : 84)) {
              track
                ..width = data.getUint16(body + (long ? 88 : 76))
                ..height = data.getUint16(body + (long ? 92 : 80));
            }
          } else if (type == 'mdia') {
            _boxes(data, body, end, (type, body, end) {
              if (type == 'mdhd') {
                final (scale, units) = _times(data, body);
                track
                  ..scale = scale
                  ..end = units;
              } else if (type == 'hdlr') {
                final handler = _type(data, body + 8);
                if (handler == 'soun') movie.hasAudio = true;
                if (handler == 'vide') track.isVideo = true;
              } else if (type == 'minf') {
                _boxes(data, body, end, (type, body, end) {
                  if (type != 'stbl') return;
                  _boxes(data, body, end, (type, body, _) {
                    if (type == 'stsz') track.samples = data.getUint32(body + 8);
                  });
                });
              }
            });
          }
        });
        movie.tracks[track.id] = track;
      case 'mvex':
        _boxes(data, body, end, (type, body, _) {
          if (type == 'trex') defaults[data.getUint32(body + 4)] = data.getUint32(body + 12);
        });
    }
  });

  for (final track in movie.tracks.values) {
    track.defaultSampleDuration = defaults[track.id] ?? 0;
  }
  return movie;
}

/// Version, time scale and duration of an `mvhd` or `mdhd` box.
(int, int) _times(ByteData data, int body) {
  final long = data.getUint8(body) == 1; // version 1 uses 64-bit times
  final scale = data.getUint32(body + (long ? 20 : 12));
  final units = long ? data.getUint64(body + 24) : data.getUint32(body + 16);
  // All ones means "unknown".
  return (scale, units == (long ? -1 : 0xFFFFFFFF) ? 0 : units);
}

/// Adds the length of one movie fragment to its tracks.
void _parseFragment(ByteData data, _Movie movie) {
  _boxes(data, 0, data.lengthInBytes, (type, body, end) {
    if (type != 'traf') return;
    _Track? track;
    var sampleDuration = 0;
    int? start;
    var length = 0;
    var samples = 0;

    _boxes(data, body, end, (type, body, _) {
      final flags = data.getUint32(body) & 0xFFFFFF;
      switch (type) {
        case 'tfhd':
          track = movie.tracks[data.getUint32(body + 4)];
          sampleDuration = track?.defaultSampleDuration ?? 0;
          if (flags & 0x08 != 0) {
            var at = body + 8;
            if (flags & 0x01 != 0) at += 8; // base data offset
            if (flags & 0x02 != 0) at += 4; // sample description index
            sampleDuration = data.getUint32(at);
          }
        case 'tfdt':
          start = data.getUint8(body) == 1 ? data.getUint64(body + 4) : data.getUint32(body + 4);
        case 'trun':
          final count = data.getUint32(body + 4);
          samples += count;
          if (flags & 0x100 == 0) {
            length += count * sampleDuration;
            return;
          }
          var at = body + 8;
          if (flags & 0x001 != 0) at += 4; // data offset
          if (flags & 0x004 != 0) at += 4; // first sample flags
          var stride = 4; // duration, then the optional fields
          for (final bit in const [0x200, 0x400, 0x800]) {
            if (flags & bit != 0) stride += 4;
          }
          for (var i = 0; i < count; i++) {
            length += data.getUint32(at + i * stride);
          }
      }
    });

    final found = track;
    if (found != null) {
      found
        ..end = (start ?? found.end) + length
        ..samples += samples;
    }
  });
}

String _type(ByteData data, int offset) =>
    String.fromCharCodes([for (var i = 0; i < 4; i++) data.getUint8(offset + i)]);
