import 'dart:io';
import 'dart:typed_data';

import 'package:dashcam/dashcam/recording_store.dart';
import 'package:dashcam/features/gallery/format.dart';
import 'package:dashcam/media/gallery_prefs.dart';
import 'package:dashcam/media/media_reader.dart';
import 'package:dashcam/media/video_item.dart';
import 'package:dashcam/media/video_library.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMedia implements MediaReader {
  int calls = 0;

  @override
  Future<VideoInfo?> describe(String path, String thumbnailPath) async {
    calls++;
    await File(thumbnailPath).writeAsString('jpg');
    return const VideoInfo(duration: Duration(seconds: 5), hasAudio: false);
  }
}

VideoItem _item(String name) =>
    VideoItem(name: name, path: name, recordedAt: VideoItem.timeFromName(name)!);

void main() {
  test('groups by day in either order', () {
    final items = [
      _item('20261223_235959_000.mp4'),
      _item('20261224_000001_000.mp4'),
      _item('20261224_180000_000.mp4'),
    ];
    final newest = groupByDay(items, newestFirst: true);
    expect(newest.map((g) => g.items.length), [2, 1]);
    expect(newest.first.items.first.name, '20261224_180000_000.mp4');
    expect(groupByDay(items, newestFirst: false).first.day, DateTime(2026, 12, 23));
  });

  test('tile size stays in range and on the step', () {
    expect(GalleryPrefs.snap(12), 30);
    expect(GalleryPrefs.snap(127), 125);
    expect(GalleryPrefs.snap(500), 200);
  });

  test('reads duration and audio from an MP4 header', () async {
    List<int> box(String type, List<int> body) => [
          ...(ByteData(4)..setUint32(0, body.length + 8)).buffer.asUint8List(),
          ...type.codeUnits,
          ...body,
        ];
    final mvhd = ByteData(20)
      ..setUint32(12, 600) // time scale
      ..setUint32(16, 3000); // duration
    final hdlr = [...List.filled(8, 0), ...'soun'.codeUnits];
    final file = File('${Directory.systemTemp.path}/header_test.mp4');
    await file.writeAsBytes([
      ...box('ftyp', 'isom'.codeUnits),
      ...box('moov', [
        ...box('mvhd', mvhd.buffer.asUint8List()),
        ...box('trak', box('mdia', box('hdlr', hdlr))),
      ]),
    ]);
    addTearDown(file.delete);
    final info = await readMp4Info(file.path);
    expect(info!.duration, const Duration(seconds: 5));
    expect(info.hasAudio, isTrue);
  });

  test('reads the time behind any prefix, for both containers', () {
    for (final name in ['My_App_20261230_231600_123.mov', '20261230_231600_123.MP4']) {
      expect(VideoItem.timeFromName(name), DateTime(2026, 12, 30, 23, 16));
      expect(RecordingStore.isVideo(name), isTrue);
    }
    expect(RecordingStore.isVideo('notes.txt'), isFalse);
  });

  test('duration text', () {
    expect(formatDuration(const Duration(seconds: 7)), '0:07');
    expect(formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
  });

  test('library caches info, hides the active file, deletes thumbnails', () async {
    final root = await Directory.systemTemp.createTemp('gallery');
    addTearDown(() => root.delete(recursive: true));
    final store = RecordingStore(documents: () async => root);
    final folder = await store.directory();
    const done = 'aDashcam_20261224_180000_000.mov';
    const active = '20261224_181000_000.mp4';
    await File('${folder.path}/$done').writeAsString('v');
    await File('${folder.path}/$active').writeAsString('v');

    final media = _FakeMedia();
    VideoLibrary open() => VideoLibrary(
        store: store, reader: media, recordingPath: () => '${folder.path}/$active');

    final library = open();
    await library.refresh();
    expect(library.items.single.name, done);
    expect(library.items.single.info!.duration, const Duration(seconds: 5));

    await open().refresh(); // second run reads the cache
    expect(media.calls, 1);

    expect(await library.delete(library.items), 0);
    expect(library.items, isEmpty);
    expect(File('${folder.path}/$done').existsSync(), isFalse);
    expect(File('${folder.path}/.thumbnails/$done.jpg').existsSync(), isFalse);
  });
}
