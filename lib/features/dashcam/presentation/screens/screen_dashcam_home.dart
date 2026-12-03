// File: lib/features/dashcam/presentation/screens/screen_dashcam_home.dart

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dashcam/core/services/service_orientation.dart';

import '../../controllers/controller_dashcam_native.dart';
import '../widgets/widget_camera_controls.dart';
import '../widgets/widget_video_album_sheet.dart';
import 'screen_fullscreen.dart';
import '../../../ads/presentation/widgets/widget_banner_ad.dart';

class ScreenDashcamHome extends StatefulWidget {
  const ScreenDashcamHome({super.key});

  @override
  State<ScreenDashcamHome> createState() => _ScreenDashcamHomeState();
}

class _ScreenDashcamHomeState extends State<ScreenDashcamHome> {
  int? _textureId;
  bool _isRecording = false;
  bool _isAlbumExpanded = false;
  List<FileSystemEntity> _videoFiles = [];

  @override
  void initState() {
    super.initState();
    _initCamera();
    _loadRecordedVideos();
  }

  Future<void> _initCamera() async {
    final id = await ControllerDashcamNative.initializeCamera();
    if (mounted) setState(() => _textureId = id);
  }

  Future<void> _loadRecordedVideos() async {
    final dir = await getApplicationDocumentsDirectory();
    final files = dir.listSync().where((e) => e.path.endsWith('.mp4')).toList();
    files.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    if (mounted) setState(() => _videoFiles = files);
  }

  Future<void> _toggleRecord() async {
    if (_isRecording) {
      final success = await ControllerDashcamNative.stopRecording();
      if (success) {
        setState(() => _isRecording = false);
        _loadRecordedVideos();
      }
    } else {
      final dir = await getApplicationDocumentsDirectory();
      final path = '${dir.path}/VID_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final success = await ControllerDashcamNative.startRecording(path);
      if (success) setState(() => _isRecording = true);
    }
  }

  void _openFullscreenCamera() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScreenFullscreen.camera(
          textureId: _textureId,
          isRecording: _isRecording,
          onRecordTap: _toggleRecord,
        ),
      ),
    );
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
  Widget build(BuildContext context) {
    final quarterTurns = OrientationScope.of(context).quarterTurns;
    final screenHeight = MediaQuery.of(context).size.height;
    final double cameraHeight =
    _isAlbumExpanded ? screenHeight * 0.28 : screenHeight * 0.45;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'Dashcam',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.black),
            onPressed: _initCamera,
          ),
        ],
      ),
      body: Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            height: cameraHeight,
            width: double.infinity,
            color: Colors.black,
            child: Stack(
              children: [
                if (_textureId != null)
                  Center(
                    child: AspectRatio(
                      aspectRatio: 9 / 16,
                      child: Texture(textureId: _textureId!),
                    ),
                  )
                else
                  const Center(child: CircularProgressIndicator(color: Colors.white)),
                WidgetCameraControls(
                  isRecording: _isRecording,
                  onRecordTap: _toggleRecord,
                  quarterTurns: quarterTurns,
                  onFullscreenTap: _openFullscreenCamera,
                ),
              ],
            ),
          ),
          Expanded(
            child: WidgetVideoAlbumSheet(
              isExpanded: _isAlbumExpanded,
              onToggleExpand: () => setState(() => _isAlbumExpanded = !_isAlbumExpanded),
              quarterTurns: quarterTurns,
              videoFiles: _videoFiles,
              onVideoTap: _playVideoFullscreen,
              onVideosChanged: _loadRecordedVideos,
            ),
          ),
          const WidgetBannerAd(),
        ],
      ),
    );
  }
}