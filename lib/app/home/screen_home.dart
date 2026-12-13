// File: lib/app/home/screen_home.dart

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dashcam/app/settings/provider_settings.dart';

import 'package:dashcam/core_link/controllers/controller_native_camera.dart';
import 'package:dashcam/core_link/widgets/widget_camera_controls.dart';
import 'package:dashcam/app/settings/widget_quick_settings.dart';
import 'package:dashcam/app/home/screen_fullscreen.dart';

import 'package:dashcam/core_link/ads/widget_banner_ad.dart';

class ScreenHome extends StatefulWidget {
  const ScreenHome({super.key});

  @override
  State<ScreenHome> createState() => _ScreenHomeState();
}

class _ScreenHomeState extends State<ScreenHome> {
  int? _textureId;
  bool _isRecording = false;

  ProviderSettings? _settings;
  bool _isCameraInitialized = false;

  @override
  void initState() {
    super.initState();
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
    ControllerNativeCamera.updateSettings(settings);
  }

  Future<void> _initCamera() async {
    final id = await ControllerNativeCamera.initializeCamera(settings: _settings);
    if (mounted) setState(() => _textureId = id);
  }

  Future<void> _toggleRecord() async {
    if (_isRecording) {
      final success = await ControllerNativeCamera.stopRecording();
      if (success) {
        setState(() => _isRecording = false);
      }
    } else {
      final dir = await getApplicationDocumentsDirectory();
      final path = '${dir.path}/VID_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final success = await ControllerNativeCamera.startRecording(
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

  @override
  void dispose() {
    _settings?.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final double cameraHeight = screenHeight * 0.70;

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
          Container(
            // TODO: tính chiều cao AppBar, TabBar rồi tính ra giá trị height
            height: cameraHeight,
            width: double.infinity,
            color: Colors.blue,
            child: Stack(
              children: [
                if (_textureId != null)
                  Center(
                    child: AspectRatio(aspectRatio: 9 / 16,
                      child: Texture(textureId: _textureId!),
                    ),
                  )
                else
                  const Center(child: CircularProgressIndicator(color: Colors.white)),
                WidgetCameraControls(
                  isRecording: _isRecording,
                  onRecordTap: _toggleRecord,
                  onFullscreenTap: _openFullscreenCamera,
                ),
              ],
            ),
          ),
          // TODO: Thêm admob banner sau
          const WidgetBannerAd(),
          // TODO: Thêm admob banner sau
        ],
      ),
    );
  }
}