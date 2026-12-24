import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../dashcam/camera_bridge.dart';

/// Native picture at its true aspect ratio; the leftover area stays black.
class NativeCameraPreview extends StatelessWidget {
  const NativeCameraPreview({super.key, required this.preview});

  final PreviewInfo preview;

  @override
  Widget build(BuildContext context) => Center(
        child: AspectRatio(aspectRatio: preview.aspectRatio, child: _surface()),
      );

  Widget _surface() {
    if (preview.textureId case final id?) return Texture(textureId: id);

    final viewType = preview.viewType;
    if (viewType == null) return const SizedBox.shrink();
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => UiKitView(
          viewType: viewType,
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          creationParamsCodec: const StandardMessageCodec(),
        ),
      TargetPlatform.android => AndroidView(
          viewType: viewType,
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          creationParamsCodec: const StandardMessageCodec(),
        ),
      _ => const SizedBox.shrink(),
    };
  }
}
