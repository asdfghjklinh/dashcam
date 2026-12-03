// File: lib/features/dashcam/presentation/screens/screen_fullscreen.dart

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:video_player/video_player.dart';
import '../../../ads/presentation/widgets/widget_banner_ad.dart';

enum FullscreenMode { camera, playback }

class ScreenFullscreen extends StatefulWidget {
  final FullscreenMode mode;
  final int? textureId;
  final bool isRecording;
  final VoidCallback? onRecordTap;
  final File? videoFile;

  const ScreenFullscreen.camera({
    super.key,
    required this.textureId,
    required this.isRecording,
    required this.onRecordTap,
  })  : mode = FullscreenMode.camera,
        videoFile = null;

  const ScreenFullscreen.playback({
    super.key,
    required this.videoFile,
  })  : mode = FullscreenMode.playback,
        textureId = null,
        isRecording = false,
        onRecordTap = null;

  @override
  State<ScreenFullscreen> createState() => _ScreenFullscreenState();
}

class _ScreenFullscreenState extends State<ScreenFullscreen> {
  int _quarterTurns = 0;
  StreamSubscription<AccelerometerEvent>? _accelSubscription;

  VideoPlayerController? _videoController;
  bool _isVideoInitialized = false;

  @override
  void initState() {
    super.initState();
    _listenSensors();

    if (widget.mode == FullscreenMode.playback && widget.videoFile != null) {
      _videoController = VideoPlayerController.file(widget.videoFile!)
        ..initialize().then((_) {
          if (mounted) {
            setState(() => _isVideoInitialized = true);
            _videoController?.play();
          }
        });
    }
  }

  void _listenSensors() {
    _accelSubscription = accelerometerEventStream().listen((event) {
      int newTurns = _quarterTurns;
      if (event.x > 5.5) {
        newTurns = 1; // Xoay ngang sang trái
      } else if (event.x < -5.5) {
        newTurns = 3; // Xoay ngang sang phải
      } else if (event.y > 5.5) {
        newTurns = 0; // Đứng
      }
      if (newTurns != _quarterTurns && mounted) {
        setState(() => _quarterTurns = newTurns);
      }
    });
  }

  @override
  void dispose() {
    _accelSubscription?.cancel();
    _videoController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Alignment mainBtnAlignment = Alignment.bottomCenter;
    Alignment exitAlignment = Alignment.bottomRight;

    if (_quarterTurns == 1) {
      mainBtnAlignment = Alignment.centerLeft;
      exitAlignment = Alignment.bottomLeft;
    } else if (_quarterTurns == 3) {
      mainBtnAlignment = Alignment.centerRight;
      exitAlignment = Alignment.topRight;
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            const WidgetBannerAd(),

            Expanded(
              child: Stack(
                children: [
                  // Nội dung Video / Live Camera
                  if (widget.mode == FullscreenMode.camera)
                    _buildCameraView()
                  else
                    _buildPlaybackView(),

                  // Nút Play/Pause
                  AnimatedAlign(
                    duration: const Duration(milliseconds: 300),
                    alignment: mainBtnAlignment,
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: widget.mode == FullscreenMode.camera
                          ? GestureDetector(
                        onTap: widget.onRecordTap,
                        child: Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                          ),
                          child: Center(
                            child: Container(
                              width: widget.isRecording ? 22 : 46,
                              height: widget.isRecording ? 22 : 46,
                              decoration: BoxDecoration(
                                color: Colors.red,
                                borderRadius: BorderRadius.circular(widget.isRecording ? 6 : 23),
                              ),
                            ),
                          ),
                        ),
                      )
                          : RotatedBox(
                        quarterTurns: _quarterTurns,
                        child: IconButton(
                          iconSize: 48,
                          icon: Icon(
                            _videoController?.value.isPlaying ?? false
                                ? Icons.pause_circle_filled
                                : Icons.play_circle_filled,
                            color: Colors.white,
                          ),
                          onPressed: () {
                            setState(() {
                              if (_videoController!.value.isPlaying) {
                                _videoController?.pause();
                              } else {
                                _videoController?.play();
                              }
                            });
                          },
                        ),
                      ),
                    ),
                  ),

                  // Nút Exit Fullscreen
                  AnimatedAlign(
                    duration: const Duration(milliseconds: 300),
                    alignment: exitAlignment,
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: RotatedBox(
                        quarterTurns: _quarterTurns,
                        child: IconButton(
                          icon: const Icon(Icons.fullscreen_exit, color: Colors.white, size: 30),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const WidgetBannerAd(),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraView() {
    return widget.textureId != null
        ? Center(
      child: AspectRatio(
        aspectRatio: 9 / 16,
        child: Texture(textureId: widget.textureId!),
      ),
    )
        : const Center(child: CircularProgressIndicator(color: Colors.white));
  }

  Widget _buildPlaybackView() {
    if (!_isVideoInitialized || _videoController == null) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }

    // Tự động xoay khung chứa video vừa khớp chiều ngang màn hình khi thiết bị nằm ngang
    return Center(
      child: RotatedBox(
        quarterTurns: _quarterTurns,
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: _videoController!.value.size.width,
            height: _videoController!.value.size.height,
            child: AspectRatio(
              aspectRatio: _videoController!.value.aspectRatio,
              child: VideoPlayer(_videoController!),
            ),
          ),
        ),
      ),
    );
  }
}