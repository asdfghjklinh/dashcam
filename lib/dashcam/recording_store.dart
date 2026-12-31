import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Where videos live, for both platforms.
///
/// Store file NAMES, not absolute paths: iOS can move the app container
/// when the app is updated.
class RecordingStore {
  /// [documents] is replaceable for tests.
  RecordingStore({Future<Directory> Function()? documents})
      : _documents = documents ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _documents;

  static const _folder = 'Recordings';

  /// Every container the Gallery accepts, on any platform.
  static const videoExtensions = ['.mp4', '.mov'];

  /// What this platform records: QuickTime on iOS, MP4 on Android.
  static String get recordingExtension =>
      defaultTargetPlatform == TargetPlatform.android ? '.mp4' : '.mov';

  static bool isVideo(String path) {
    final lower = path.toLowerCase();
    return videoExtensions.any(lower.endsWith);
  }

  Future<Directory> directory() async {
    final documents = await _documents();
    return Directory('${documents.path}/$_folder').create(recursive: true);
  }

  Future<String> newPath(String appName, [DateTime? time]) async {
    final folder = await directory();
    return '${folder.path}/${fileName(appName, time ?? DateTime.now())}';
  }

  /// aDashcam_20261230_231600_123.mov
  static String fileName(String appName, DateTime t, {String? extension}) {
    String pad(int n, [int width = 2]) => n.toString().padLeft(width, '0');
    // No path separators or reserved characters, and no hidden files.
    final safe = appName
        .replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'^[.\s]+|\s+$'), '');
    return '${safe.isEmpty ? 'aDashcam' : safe}_'
        '${t.year}${pad(t.month)}${pad(t.day)}_'
        '${pad(t.hour)}${pad(t.minute)}${pad(t.second)}_${pad(t.millisecond, 3)}'
        '${extension ?? recordingExtension}';
  }

  /// In no particular order; the Gallery sorts by recording time.
  Future<List<File>> list() async => (await directory())
      .list()
      .where((e) => e is File && isVideo(e.path))
      .cast<File>()
      .toList();
}
