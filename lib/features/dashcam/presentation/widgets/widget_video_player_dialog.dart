// File: lib/features/dashcam/presentation/widgets/widget_video_player_dialog.dart

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

class WidgetVideoPlayerDialog extends StatefulWidget {
  final File videoFile;

  const WidgetVideoPlayerDialog({super.key, required this.videoFile});

  @override
  State<WidgetVideoPlayerDialog> createState() => _WidgetVideoPlayerDialogState();
}

class _WidgetVideoPlayerDialogState extends State<WidgetVideoPlayerDialog> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(widget.videoFile)
      ..initialize().then((_) {
        setState(() => _isInitialized = true);
        _controller.play();
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: const EdgeInsets.all(16),
      child: Stack(
        alignment: Alignment.center,
        children: [
          _isInitialized
              ? AspectRatio(
            aspectRatio: _controller.value.aspectRatio,
            child: VideoPlayer(_controller),
          )
              : const CircularProgressIndicator(color: Colors.white),

          // Nút Đóng
          Positioned(
            top: 10,
            right: 10,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 28),
              onPressed: () => Navigator.pop(context),
            ),
          ),

          // Play / Pause Toggle
          if (_isInitialized)
            GestureDetector(
              onTap: () {
                setState(() {
                  _controller.value.isPlaying ? _controller.pause() : _controller.play();
                });
              },
              child: Container(
                color: Colors.transparent,
                height: double.infinity,
                width: double.infinity,
                child: Icon(
                  _controller.value.isPlaying ? Icons.pause_circle_outline : Icons.play_circle_outline,
                  color: Colors.white.withOpacity(0.7),
                  size: 64,
                ),
              ),
            ),
        ],
      ),
    );
  }
}