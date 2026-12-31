import 'package:app_kit/app_kit.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:share_plus/share_plus.dart';

import '../../media/gallery_prefs.dart';
import '../../media/video_item.dart';
import '../../media/video_library.dart';

/// Share and delete, used by both the grid and the viewer.
class GalleryActions {
  const GalleryActions({
    required this.library,
    required this.prefs,
    required this.orientation,
  });

  final VideoLibrary library;
  final SettingsController<GalleryPrefs> prefs;
  final ValueNotifier<ViewOrientation> orientation;

  /// [anchor] is the button's context; iPad points the share sheet at it.
  /// The system sheet itself follows the interface, which stays portrait.
  Future<void> share(BuildContext anchor, List<VideoItem> items) async {
    if (items.isEmpty) return;
    Rect? origin;
    final box = anchor.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      // Two corners, so the rect stays correct inside a rotated subtree.
      origin = Rect.fromPoints(
        box.localToGlobal(Offset.zero),
        box.localToGlobal(box.size.bottomRight(Offset.zero)),
      );
    }
    try {
      Analytics.instance.logEvent('video_share', {'count': items.length});
      await SharePlus.instance.share(ShareParams(
        files: [
          for (final item in items)
            XFile(
              item.path,
              mimeType:
                  item.name.toLowerCase().endsWith('.mov') ? 'video/quicktime' : 'video/mp4',
            ),
        ],
        sharePositionOrigin: origin,
      ));
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
    }
  }

  /// Asks first unless the user turned that off. Returns true when deleted.
  Future<bool> delete(BuildContext context, List<VideoItem> items) async {
    if (items.isEmpty) return false;
    if (prefs.value.confirmDelete) {
      final choice = await showDestructiveDialog(
        context: context,
        orientation: orientation,
        title: context.tr('gallery.deleteTitle').replaceAll('{n}', '${items.length}'),
        message: context.tr('gallery.deleteMessage'),
        confirmLabel: context.tr('gallery.delete'),
        dontAskLabel: context.tr('gallery.dontAskAgain'),
      );
      if (!choice.confirmed) return false;
      if (choice.dontAskAgain) await prefs.update((p) => p.copyWith(confirmDelete: false));
    }
    final failed = await library.delete(items);
    Analytics.instance.logEvent('video_delete', {'count': items.length, 'failed': failed});
    return failed == 0;
  }
}
