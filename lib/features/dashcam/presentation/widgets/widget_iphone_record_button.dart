// File: lib/features/dashcam/presentation/widgets/widget_iphone_record_button.dart

import 'package:flutter/material.dart';

class IPhoneRecordButton extends StatelessWidget {
  final bool isRecording;
  final VoidCallback onTap;

  const IPhoneRecordButton({
    super.key,
    required this.isRecording,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 54,
        height: 54,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
        ),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            width: isRecording ? 20 : 44,
            height: isRecording ? 20 : 44,
            decoration: BoxDecoration(
              color: Colors.red,
              borderRadius: BorderRadius.circular(isRecording ? 6 : 22),
            ),
          ),
        ),
      ),
    );
  }
}