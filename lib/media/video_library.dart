import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../dashcam/recording_store.dart';
import 'media_reader.dart';
import 'video_item.dart';

/// The videos on disk, with cached thumbnails and durations next to them:
///
///     Recordings/aDashcam_20261230_231600_000.mov
///     Recordings/.thumbnails/aDashcam_20261230_231600_000.mov.jpg  (+ .json)
class VideoLibrary extends ChangeNotifier {
  VideoLibrary({
    required this.store,
    required this.reader,
    required this.recordingPath,
  });

  static const _cacheFolder = '.thumbnails';

  final RecordingStore store;
  final MediaReader reader;

  /// The file being written right now; it is hidden until it is finished.
  final String? Function() recordingPath;

  List<VideoItem> get items => _items;
  List<VideoItem> _items = const [];

  /// False until the first scan of the folder has finished.
  bool loaded = false;

  Future<void>? _running;
  bool _again = false;
  bool _disposed = false;

  /// Rescans the folder, then fills in missing thumbnails one at a time.
  /// Calls made while a scan is running are merged into one more scan.
  Future<void> refresh() {
    _again = true;
    return _running ??= _run().whenComplete(() => _running = null);
  }

  Future<void> _run() async {
    while (_again && !_disposed) {
      _again = false;
      try {
        await _scan();
      } catch (error, stack) {
        FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
      }
      loaded = true;
      _notify();
    }
  }

  Future<void> _scan() async {
    final files = await store.list();
    final cache = await _cacheDirectory();
    final skip = _nameOf(recordingPath() ?? '');
    final found = <VideoItem>[];

    for (final file in files) {
      final name = _nameOf(file.path);
      if (name == skip) continue;
      var item = VideoItem(
        name: name,
        path: file.path,
        recordedAt: VideoItem.timeFromName(name) ?? await file.lastModified(),
      );
      final info = await _readCache(cache, name);
      if (info != null) item = item.withInfo(info, '${cache.path}/$name.jpg');
      found.add(item);
    }
    _items = found;
    loaded = true;
    _notify();

    for (final item in found.where((i) => i.info == null).toList()) {
      if (_disposed || _again) return; // a newer scan takes over
      final thumbnail = '${cache.path}/${item.name}.jpg';
      final info = await reader.describe(item.path, thumbnail);
      if (!_items.any((i) => i.name == item.name)) {
        await _deleteCache(cache, item.name); // deleted while we were reading it
        continue;
      }
      if (info == null) continue; // retried on the next refresh
      await File('${cache.path}/${item.name}.json').writeAsString(jsonEncode(info.toJson()));
      _items = [
        for (final i in _items) i.name == item.name ? i.withInfo(info, thumbnail) : i,
      ];
      _notify();
    }
  }

  /// Removes the videos together with their thumbnails.
  /// Returns how many could not be deleted.
  Future<int> delete(Iterable<VideoItem> targets) async {
    final cache = await _cacheDirectory();
    final removed = <String>{};
    var failed = 0;
    for (final item in targets.toList()) {
      try {
        final file = File(item.path);
        if (await file.exists()) await file.delete();
        removed.add(item.name);
        await _deleteCache(cache, item.name);
      } on FileSystemException catch (error, stack) {
        failed++;
        FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
      }
    }
    _items = [for (final i in _items) if (!removed.contains(i.name)) i];
    _notify();
    return failed;
  }

  Future<Directory> _cacheDirectory() async =>
      Directory('${(await store.directory()).path}/$_cacheFolder').create(recursive: true);

  Future<VideoInfo?> _readCache(Directory cache, String name) async {
    try {
      final json = File('${cache.path}/$name.json');
      if (!await json.exists() || !await File('${cache.path}/$name.jpg').exists()) return null;
      return VideoInfo.fromMap(jsonDecode(await json.readAsString()));
    } on Exception {
      return null; // damaged cache: build it again
    }
  }

  Future<void> _deleteCache(Directory cache, String name) async {
    for (final suffix in ['.jpg', '.json']) {
      final file = File('${cache.path}/$name$suffix');
      if (await file.exists()) await file.delete();
    }
  }

  static String _nameOf(String path) => path.substring(path.lastIndexOf('/') + 1);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
