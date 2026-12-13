// File: lib/core_link/widgets/widget_camera_controls.dart

import 'package:flutter/material.dart';

import 'package:dashcam/app/settings/widget_quick_settings.dart';

class WidgetCameraControls extends StatelessWidget {
  final bool isRecording;
  final VoidCallback onRecordTap;
  final VoidCallback onFullscreenTap;

  const WidgetCameraControls({
    super.key,
    required this.isRecording,
    required this.onRecordTap,
    required this.onFullscreenTap,
  });

  void _quickSettings(BuildContext context) {
    WidgetQuickSettings.show(context);
  }

  @override
  Widget build(BuildContext context) {
    const double paddingRecord = 12.0; // Padding nút quay phim với cạnh dưới
    const double paddingFullscreen = 8.0; // Padding nút fullscreen và QuickSettings

    return Stack(
      children: [
        // Nút Quay Phim (Luôn nằm giữa CẠNH DƯỚI máy)
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(paddingRecord),
            child: GestureDetector(
              onTap: onRecordTap,
              child: Container(
                width: 52,
                height: 52,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 3),
                ),
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200), // Hiệu ứng bấm
                    width: isRecording ? 20 : 42,
                    height: isRecording ? 20 : 42,
                    decoration: BoxDecoration(
                      color: Colors.red,
                      borderRadius: BorderRadius.circular(isRecording ? 6 : 21),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        // Nút Fullscreen (Luôn nằm GÓC PHẢI của CẠNH DƯỚI máy)
        Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.all(paddingFullscreen),
            child: IconButton(
              icon: const Icon(Icons.fullscreen, color: Colors.white, size: 28),
              onPressed: onFullscreenTap,
            ),
          ),
        ),

        Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.all(paddingFullscreen),
            child: IconButton(
              icon: const Icon(Icons.settings_brightness, color: Colors.white),
              onPressed: () => _quickSettings(context),
            ),
          ),
        ),

      ],
    );
  }
}