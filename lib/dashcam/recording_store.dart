import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Where videos live, for both platforms. The Gallery will build on this.
///
/// Store file NAMES, not absolute paths: iOS can move the app container
/// when the app is updated.
class RecordingStore {
  /// [documents] is replaceable for tests.
  RecordingStore({Future<Directory> Function()? documents})
      : _documents = documents ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _documents;

  static const _folder = 'Recordings';
  static const extension = '.mp4';

  Future<Directory> directory() async {
    final documents = await _documents();
    return Directory('${documents.path}/$_folder').create(recursive: true);
  }

  Future<String> newPath([DateTime? time]) async {
    final folder = await directory();
    return '${folder.path}/${fileName(time ?? DateTime.now())}';
  }

  /// Sorts by time as plain text: 20261224_002659_123.mp4
  static String fileName(DateTime t) {
    String pad(int n, [int width = 2]) => n.toString().padLeft(width, '0');
    return '${t.year}${pad(t.month)}${pad(t.day)}_'
        '${pad(t.hour)}${pad(t.minute)}${pad(t.second)}_${pad(t.millisecond, 3)}$extension';
  }

  /// Newest first.
  Future<List<File>> list() async {
    final files = await (await directory())
        .list()
        .where((e) => e is File && e.path.endsWith(extension))
        .cast<File>()
        .toList();
    return files..sort((a, b) => b.path.compareTo(a.path));
  }
}
