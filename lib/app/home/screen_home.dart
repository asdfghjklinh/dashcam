// File: lib/app/home/screen_home.dart

import 'package:dashcam/core_link/sound_mng.dart';
import 'package:dashcam/core_link/z_debug/debug_provider.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dashcam/app/app_tab_bar.dart';
import 'package:dashcam/app/settings/provider_settings.dart';

import 'package:dashcam/core_link/controllers/controller_native_camera.dart';
import 'package:dashcam/core_link/widgets/widget_camera_controls.dart';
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

  late final SoundManager _soundManager;

  @override
  void initState() {
    super.initState();
    _soundManager = SoundManager();
    _initSoundAndListener();
  }

  Future<void> _initSoundAndListener() async {
    await _soundManager.initialize();
    if (!mounted) return;

    ControllerNativeCamera.listenNativeEvents(
      onSafetyAlert: (rawAlert) {
        if (!mounted) return;
        // final soundAlert = alert['soundAlert'] as bool? ?? true;
        // if (soundAlert) {
        //   _beepPlayer.playPipPip();
        // }
        final payload = SafetyAlertPayload.fromMap(rawAlert);
        if (payload.soundAlert) {
          zLog('------> onSafetyAlert: payload=$rawAlert)');
          _soundManager.play();
        }
      },
    );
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
    _soundManager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      appBar: MyAppBar(title: 'aDashcam'),
      body: Column(
        children: [
          Expanded( // Tự động co giãn cameraHeight tương thích. Không set cứng
            child: Container(
              width: double.infinity,
              color: Colors.black,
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
          ),
          // TODO: Thêm admob banner sau
          // const WidgetBannerAd(),
          // TODO: Thêm admob banner sau
        ],
      ),
    );
  }
}