import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

/// iOS Camera shutter: white ring, red disc that morphs into a rounded square.
class RecordButton extends StatelessWidget {
  const RecordButton({
    super.key,
    required this.isRecording,
    required this.enabled,
    required this.semanticLabel,
    required this.onPressed,
    this.size = 72,
  });

  final bool isRecording;
  final bool enabled;
  final String semanticLabel;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final inner = isRecording ? size * 0.42 : size * 0.80;
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel,
      child: GestureDetector(
        onTap: enabled
            ? () {
                HapticFeedback.mediumImpact();
                onPressed();
              }
            : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: CupertinoColors.white, width: 4),
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              width: inner,
              height: inner,
              decoration: BoxDecoration(
                color: CupertinoColors.systemRed,
                borderRadius: BorderRadius.circular(isRecording ? 6 : size / 2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
