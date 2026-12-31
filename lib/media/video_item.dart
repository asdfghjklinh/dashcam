import 'package:flutter/foundation.dart';

import 'mp4_info.dart';

@immutable
class VideoItem {
  const VideoItem({
    required this.name,
    required this.path,
    required this.recordedAt,
    this.info,
    this.thumbnailPath,
  });

  /// File name, unique within the library.
  final String name;
  final String path;
  final DateTime recordedAt;

  /// null until native has read the file, or when it is unreadable.
  final VideoInfo? info;
  final String? thumbnailPath;

  VideoItem withInfo(VideoInfo info, String thumbnailPath) => VideoItem(
        name: name,
        path: path,
        recordedAt: recordedAt,
        info: info,
        thumbnailPath: thumbnailPath,
      );

  /// The time at the end of the name, after any app name prefix.
  static final _stamp = RegExp(r'(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})_\d{3}\.\w+$');

  /// Reads the time out of RecordingStore.fileName(); null for other names.
  static DateTime? timeFromName(String name) {
    final match = _stamp.firstMatch(name);
    if (match == null) return null;
    final v = [for (var i = 1; i <= 6; i++) int.parse(match.group(i)!)];
    return DateTime(v[0], v[1], v[2], v[3], v[4], v[5]);
  }
}

/// Videos of one calendar day.
typedef DayGroup = ({DateTime day, List<VideoItem> items});

/// Groups and sorts for display. Names start with the time, so they order
/// videos recorded within the same second too.
List<DayGroup> groupByDay(Iterable<VideoItem> items, {required bool newestFirst}) {
  final sorted = items.toList()
    ..sort((a, b) {
      final byTime = a.recordedAt.compareTo(b.recordedAt);
      final result = byTime != 0 ? byTime : a.name.compareTo(b.name);
      return newestFirst ? -result : result;
    });
  final groups = <DayGroup>[];
  for (final item in sorted) {
    final t = item.recordedAt;
    final day = DateTime(t.year, t.month, t.day);
    if (groups.isEmpty || groups.last.day != day) groups.add((day: day, items: []));
    groups.last.items.add(item);
  }
  return groups;
}
