import 'dart:ui' show FontFeature;

import 'package:cupertino_ui/cupertino_ui.dart';

String formatDuration(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

class RecordingTimer extends StatelessWidget {
  const RecordingTimer({super.key, required this.elapsed, this.muted = false});

  final ValueNotifier<Duration> elapsed;

  /// Shows a crossed-out microphone: this video has no sound.
  final bool muted;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: CupertinoColors.systemRed,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (muted)
                const Padding(
                  padding: EdgeInsets.only(right: 6),
                  child: Icon(CupertinoIcons.mic_slash_fill,
                      size: 16, color: CupertinoColors.white),
                ),
              ValueListenableBuilder<Duration>(
                valueListenable: elapsed,
                builder: (context, value, _) => Text(
                  formatDuration(value),
                  style: const TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}
