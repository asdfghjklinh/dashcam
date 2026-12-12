// File: lib/features/dashcam/presentation/widgets/widget_camera_controls.dart

import 'package:flutter/material.dart';

class WidgetCameraControls extends StatelessWidget {
  final bool isRecording;
  final VoidCallback onRecordTap;
  final VoidCallback onFullscreenTap;
  // final int quarterTurns; // 0: Dọc, 1: Ngang Trái, 3: Ngang Phải

  const WidgetCameraControls({
    super.key,
    required this.isRecording,
    required this.onRecordTap,
    required this.onFullscreenTap,
    // required this.quarterTurns,
  });

  @override
  Widget build(BuildContext context) {
    // Ánh xạ lại Alignment chính xác theo hướng hạ xuống CẠNH DƯỚI thực tế của điện thoại
    Alignment recordAlignment = Alignment.bottomCenter;
    Alignment fullscreenAlignment = Alignment.bottomRight;

    // if (quarterTurns == 1) {
    //   // Xoay ngang sang trái: Cạnh dưới điện thoại tương ứng với cạnh TRÁI khung hình Flutter
    //   recordAlignment = Alignment.centerLeft;
    //   fullscreenAlignment = Alignment.bottomLeft;
    // } else if (quarterTurns == 3) {
    //   // Xoay ngang sang phải: Cạnh dưới điện thoại tương ứng với cạnh PHẢI khung hình Flutter
    //   recordAlignment = Alignment.centerRight;
    //   fullscreenAlignment = Alignment.topRight;
    // }

    return Stack(
      children: [
        // Nút Quay Phim (Luôn nằm giữa CẠNH DƯỚI máy)
        AnimatedAlign(
          duration: const Duration(milliseconds: 300),
          alignment: recordAlignment,
          child: Padding(
            padding: const EdgeInsets.all(12.0),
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
                    duration: const Duration(milliseconds: 200),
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
        AnimatedAlign(
          duration: const Duration(milliseconds: 300),
          alignment: fullscreenAlignment,
          child: Padding(
            padding: const EdgeInsets.all(8.0),
            // child: RotatedBox(
            //   quarterTurns: quarterTurns,
              child: IconButton(
                icon: const Icon(Icons.fullscreen, color: Colors.white, size: 28),
                onPressed: onFullscreenTap,
              ),
            // ),
          ),
        ),
      ],
    );
  }
}