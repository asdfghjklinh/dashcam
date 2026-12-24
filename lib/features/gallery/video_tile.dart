import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../../media/video_item.dart';
import 'format.dart';

/// Thumbnail with a play badge, duration, and a tick box while selecting.
class VideoTile extends StatelessWidget {
  const VideoTile({
    super.key,
    required this.item,
    required this.selecting,
    required this.selected,
    required this.onTap,
  });

  final VideoItem item;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = item.info?.duration;

    return Semantics(
      button: true,
      selected: selected,
      label: '${formatTime(item.recordedAt)}, '
          '${duration == null ? '' : formatDuration(duration)}',
      child: GestureDetector(
        onTap: onTap,
        child: LayoutBuilder(builder: (context, box) {
          final badge = (box.maxWidth * 0.32).clamp(12.0, 44.0);
          final tick = (box.maxWidth * 0.3).clamp(12.0, 22.0);
          // Too small to read below this width.
          final showDuration = box.maxWidth >= 56;
          return Stack(
            fit: StackFit.expand,
            children: [
              VideoThumbnail(path: item.thumbnailPath),
              if (selected) const ColoredBox(color: Color(0x55FFFFFF)),
              Center(
                child: Container(
                  width: badge,
                  height: badge,
                  decoration: const BoxDecoration(
                    color: Color(0x80000000),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(CupertinoIcons.play_fill,
                      size: badge * 0.5, color: CupertinoColors.white),
                ),
              ),
              if (duration != null && showDuration)
                Positioned(
                  right: 4,
                  bottom: 3,
                  child: Text(
                    formatDuration(duration),
                    style: const TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      shadows: [Shadow(color: Color(0xCC000000), blurRadius: 4)],
                    ),
                  ),
                ),
              if (selecting)
                Positioned(
                  top: 2,
                  right: 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? CupertinoColors.white : const Color(0x55000000),
                    ),
                    child: Icon(
                      selected ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
                      size: tick,
                      color: selected ? CupertinoColors.activeBlue : CupertinoColors.white,
                    ),
                  ),
                ),
            ],
          );
        }),
      ),
    );
  }
}

/// Placeholder until native has produced the picture (or if it cannot).
class VideoThumbnail extends StatelessWidget {
  const VideoThumbnail({super.key, required this.path, this.fit = BoxFit.cover});

  final String? path;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: CupertinoDynamicColor.resolve(CupertinoColors.systemGrey4, context),
    );
    final path = this.path;
    if (path == null) return placeholder;
    return Image.file(
      File(path),
      fit: fit,
      cacheWidth: 480,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}
