import 'package:flutter/widgets.dart';

import 'view_orientation.dart';

/// Lays out [child] as if the screen itself had rotated: width/height swap and
/// safe-area insets move with it. The widget stays in the tree for every
/// orientation, so child state (scroll position, etc.) survives rotation.
class OrientedBox extends StatelessWidget {
  const OrientedBox({super.key, required this.orientation, required this.child});

  final ValueNotifier<ViewOrientation> orientation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ViewOrientation>(
      valueListenable: orientation,
      child: child,
      builder: (context, value, child) {
        final media = MediaQuery.of(context);
        final turns = value.quarterTurns;
        return RotatedBox(
          quarterTurns: turns,
          child: MediaQuery(
            data: media.copyWith(
              size: turns.isOdd ? media.size.flipped : media.size,
              padding: _rotate(media.padding, turns),
              viewPadding: _rotate(media.viewPadding, turns),
              viewInsets: _rotate(media.viewInsets, turns),
            ),
            child: child!,
          ),
        );
      },
    );
  }

  static EdgeInsets _rotate(EdgeInsets p, int turns) => switch (turns) {
        1 => EdgeInsets.fromLTRB(p.top, p.right, p.bottom, p.left),
        3 => EdgeInsets.fromLTRB(p.bottom, p.left, p.top, p.right),
        _ => p,
      };
}

/// Spins a small, square-ish item (icon, icon + label) in place.
class OrientedGlyph extends StatelessWidget {
  const OrientedGlyph({
    super.key,
    required this.orientation,
    required this.extent,
    required this.child,
  });

  final ValueNotifier<ViewOrientation> orientation;
  final double extent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ViewOrientation>(
      valueListenable: orientation,
      child: SizedBox.square(
        dimension: extent,
        child: FittedBox(fit: BoxFit.scaleDown, child: child),
      ),
      builder: (context, value, child) => AnimatedRotation(
        turns: value.turns,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
        child: child,
      ),
    );
  }
}
