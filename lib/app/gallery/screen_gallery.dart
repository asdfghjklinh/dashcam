// File: lib/app/gallery/screen_gallery.dart

import 'dart:io';
import 'package:dashcam/app/gallery/widget_video_album_sheet.dart';
import 'package:flutter/material.dart';
import 'package:dashcam/core_link/services/service_mng_orientation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:dashcam/app/home/screen_fullscreen.dart';

class ScreenGallery extends StatefulWidget {
  const ScreenGallery({super.key});

  @override
  State<ScreenGallery> createState() => _ScreenGalleryState();
}

class _ScreenGalleryState extends State<ScreenGallery> {
  List<FileSystemEntity> _videoFiles = [];

  @override
  void initState() {
    super.initState();
    _loadRecordedVideos();
  }

  Future<void> _loadRecordedVideos() async {
    final dir = await getApplicationDocumentsDirectory();
    final files = dir.listSync().where((e) => e.path.endsWith('.mp4')).toList();
    files.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    if (mounted) setState(() => _videoFiles = files);
  }

  void _playVideoFullscreen(File file) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScreenFullscreen.playback(videoFile: file),
      ),
    );
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quarterTurns = OrientationScope.of(context).quarterTurns;

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'Gallery',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
        ),
      ),
      body: Center(
        child: RotatedBox(
          quarterTurns: quarterTurns,
          child: WidgetGallery(
            videoFiles: _videoFiles,
            onVideoTap: _playVideoFullscreen,
            onVideosChanged: _loadRecordedVideos,
          ),
        ),
      ),
    );
  }
}