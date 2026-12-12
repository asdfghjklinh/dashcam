// File: lib/features/dashcam/presentation/screens/screen_dashcam_home.dart

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dashcam/core/services/service_orientation.dart';
import 'package:dashcam/features/settings/providers/provider_settings.dart';

import '../../controllers/controller_dashcam_native.dart';
import '../widgets/widget_camera_controls.dart';
import '../widgets/widget_quick_settings.dart';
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

  ProviderSettings? _settings;
  bool _isCameraInitialized = false;

  @override
  void initState() {
    super.initState();
    _loadRecordedVideos();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final currentSettings = SettingsScope.of(context);
    if (_settings != currentSettings) {
      _settings?.removeListener(_onSettingsChanged);
      _settings = currentSettings;
      _settings?.addListener(_onSettingsChanged);
    }

    if (!_isCameraInitialized && _settings != null) {
      _isCameraInitialized = true;
      _initCamera();
    }
  }

  void _quickSettings(BuildContext context) {
    WidgetQuickSettings.show(context);
  }

  // TODO: gọi callback này ngay lập tức khi phát hiện (_settings != currentSettings)
  // Sẽ làm gọi hàm này ngay mỗi khi có 1 settings thay đổi, sẽ làm gọi lặp đi lặp lại nhiều lần
  // TODO: sau khi WidgetQuickSettings biến mất, thì mới gọi hàm _onSettingsChanged 1 lần duy nhất
  // chuuyển hàm show thành Future
  void _onSettingsChanged() {
    final settings = _settings;
    if (settings == null || _textureId == null) return;
    // Gửi cài đặt mới (Hướng màn hình, Độ phân giải, ADAS, Đơn vị...) xuống Native ngay lập tức
    ControllerDashcamNative.updateSettings(settings);
  }

  Future<void> _initCamera() async {
    final id = await ControllerDashcamNative.initializeCamera(settings: _settings);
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
      final success = await ControllerDashcamNative.startRecording(
        path,
        settings: _settings,
      );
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
  void dispose() {
    _settings?.removeListener(_onSettingsChanged);
    super.dispose();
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
            icon: const Icon(Icons.settings_brightness_outlined, color: Colors.black),
            onPressed: () => _quickSettings(context),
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
                  // quarterTurns: quarterTurns,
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
          // TODO: Thêm admob banner sau
          // const WidgetBannerAd(),
          // TODO: Thêm admob banner sau
        ],
      ),
    );
  }
}