import 'dart:ui' show FontFeature;

import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

import '../../dashcam/camera_bridge.dart';

/// Blinking red "125 / 120 km/h" in the middle of the screen, on any tab.
/// Touches pass through it.
class SpeedAlertOverlay extends StatelessWidget {
  const SpeedAlertOverlay({super.key, required this.alert, required this.orientation});

  final ValueNotifier<SpeedAlert?> alert;
  final ValueNotifier<ViewOrientation> orientation;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ValueListenableBuilder<SpeedAlert?>(
          valueListenable: alert,
          builder: (context, value, _) => value == null
              ? const SizedBox.shrink()
              : OrientedBox(
                  orientation: orientation,
                  child: Center(
                    child: _Blinking(
                      child: Semantics(
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0x99000000),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            '${value.speed} / ${value.limit} ${value.unit}',
                            style: const TextStyle(
                              color: CupertinoColors.systemRed,
                              fontSize: 40,
                              fontWeight: FontWeight.w800,
                              decoration: TextDecoration.none,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      );
}

class _Blinking extends StatefulWidget {
  const _Blinking({required this.child});

  final Widget child;

  @override
  State<_Blinking> createState() => _BlinkingState();
}

class _BlinkingState extends State<_Blinking> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  )..repeat(reverse: true);

  late final Animation<double> _opacity = Tween(begin: 0.2, end: 1.0).animate(_controller);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _opacity, child: widget.child);
}
