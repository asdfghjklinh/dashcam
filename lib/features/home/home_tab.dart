import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

import '../../dashcam/dashcam_controller.dart';
import 'camera_preview.dart';
import 'record_button.dart';
import 'recording_timer.dart';

/// Camera screen. The preview and shutter stay put (like iOS Camera);
/// only the text overlays rotate to the viewer.
class HomeTab extends StatelessWidget {
  const HomeTab({
    super.key,
    required this.dashcam,
    required this.orientation,
    this.timerTopOffset = 12,
    this.recordBottomOffset = 16,
  });

  final DashcamController dashcam;
  final ValueNotifier<ViewOrientation> orientation;

  /// Raise this if the timer covers the native text overlay.
  final double timerTopOffset;
  final double recordBottomOffset;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: dashcam,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          if (dashcam.preview case final preview?) NativeCameraPreview(preview: preview),
          OrientedBox(
            orientation: orientation,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (dashcam.isRecording)
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.only(top: timerTopOffset),
                      child: RecordingTimer(
                        elapsed: dashcam.elapsed,
                        muted: !dashcam.hasAudio,
                      ),
                    ),
                  ),
                Center(child: _status(context)),
              ],
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.only(bottom: recordBottomOffset),
              child: RecordButton(
                isRecording: dashcam.isRecording,
                enabled: dashcam.status == DashcamStatus.ready && !dashcam.isBusy,
                semanticLabel: context.tr(dashcam.isRecording ? 'home.stop' : 'home.record'),
                onPressed: dashcam.toggleRecording,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _status(BuildContext context) {
    switch (dashcam.status) {
      case DashcamStatus.starting:
        return Text(context.tr('home.starting'));
      case DashcamStatus.failed:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.tr('home.failed')),
            if (dashcam.error case final error?)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(context.tr('error.${error.wire}'), textAlign: TextAlign.center),
              ),
            CupertinoButton(onPressed: dashcam.start, child: Text(context.tr('home.retry'))),
          ],
        );
      case DashcamStatus.ready:
        final error = dashcam.error;
        return error == null
            ? null
            : Text(context.tr('error.${error.wire}'), textAlign: TextAlign.center);
    }
  }
}
