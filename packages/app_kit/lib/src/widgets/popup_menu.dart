import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../orientation/oriented.dart';
import '../orientation/view_orientation.dart';
import 'settings_section.dart';

/// Rows are #1C1C1E in dark mode; the menu floating over them is lighter.
const _menuColor = CupertinoDynamicColor.withBrightness(
  color: Color(0xFFFFFFFF),
  darkColor: Color(0xFF363638),
);

/// Converts a rect from portrait screen coordinates into the coordinates of a
/// full-screen [OrientedBox] rotated by [quarterTurns].
Rect toRotatedFrame(Rect r, Size screen, int quarterTurns) => switch (quarterTurns) {
      1 => Rect.fromLTRB(r.top, screen.width - r.right, r.bottom, screen.width - r.left),
      3 => Rect.fromLTRB(screen.height - r.bottom, r.left, screen.height - r.top, r.right),
      _ => r,
    };

/// iOS-style pull-down menu next to the widget owning [context].
/// Tapping outside, or rotating the phone, dismisses it.
Future<T?> showPopupMenu<T>({
  required BuildContext context,
  required ValueNotifier<ViewOrientation> orientation,
  required List<T> options,
  required T selected,
  required String Function(T) labelOf,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.context.findRenderObject()! as RenderBox;
  final box = context.findRenderObject()! as RenderBox;
  final onScreen = Rect.fromPoints(
    box.localToGlobal(Offset.zero, ancestor: overlay),
    box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
  );
  final anchor = toRotatedFrame(onScreen, overlay.size, orientation.value.quarterTurns);

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: context.tr('common.cancel'),
    barrierColor: const Color(0x00000000),
    transitionDuration: const Duration(milliseconds: 180),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (_, _, _) => _PopupMenu<T>(
      orientation: orientation,
      anchor: anchor,
      options: options,
      selected: selected,
      labelOf: labelOf,
    ),
  );
}

class _PopupMenu<T> extends StatefulWidget {
  const _PopupMenu({
    required this.orientation,
    required this.anchor,
    required this.options,
    required this.selected,
    required this.labelOf,
  });

  final ValueNotifier<ViewOrientation> orientation;
  final Rect anchor;
  final List<T> options;
  final T selected;
  final String Function(T) labelOf;

  @override
  State<_PopupMenu<T>> createState() => _PopupMenuState<T>();
}

class _PopupMenuState<T> extends State<_PopupMenu<T>> {
  @override
  void initState() {
    super.initState();
    widget.orientation.addListener(_dismiss);
  }

  @override
  void dispose() {
    widget.orientation.removeListener(_dismiss);
    super.dispose();
  }

  /// The anchor is stale once the content rotates. After an option is picked
  /// this widget lives on for the fade-out, so a plain pop() here would pop the
  /// screen underneath. Remove only our own route, and only if still active.
  void _dismiss() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) Navigator.of(context).removeRoute(route);
  }

  @override
  Widget build(BuildContext context) {
    return OrientedBox(
      orientation: widget.orientation,
      child: Builder(
        builder: (context) => CustomSingleChildLayout(
          delegate: _MenuPosition(widget.anchor, MediaQuery.paddingOf(context)),
          child: _menu(context),
        ),
      ),
    );
  }

  Widget _menu(BuildContext context) {
    final background = CupertinoDynamicColor.resolve(_menuColor, context);
    final separator = CupertinoDynamicColor.resolve(CupertinoColors.separator, context);
    final radius = BorderRadius.circular(14);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 30)],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: ColoredBox(
            color: background.withValues(alpha: 0.94),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, option) in widget.options.indexed) ...[
                    if (i > 0)
                      Container(
                        height: 1 / MediaQuery.devicePixelRatioOf(context),
                        color: separator,
                      ),
                    OptionRow(
                      label: widget.labelOf(option),
                      selected: option == widget.selected,
                      onTap: () => Navigator.of(context).pop(option),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Below the anchor if it fits, otherwise above, otherwise pinned on screen.
/// Right edge follows the anchor's value column.
class _MenuPosition extends SingleChildLayoutDelegate {
  _MenuPosition(this.anchor, this.safe);

  static const _margin = 8.0;
  static const _width = 250.0;

  final Rect anchor;
  final EdgeInsets safe;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = math.min(_width, constraints.maxWidth - 2 * _margin);
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: math.max(0, constraints.maxHeight - safe.vertical - 2 * _margin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final minTop = safe.top + _margin;
    final maxBottom = size.height - safe.bottom - _margin;
    final double top;
    if (anchor.bottom + child.height <= maxBottom) {
      top = math.max(minTop, anchor.bottom);
    } else if (anchor.top - child.height >= minTop) {
      top = anchor.top - child.height;
    } else {
      top = math.max(minTop, maxBottom - child.height);
    }
    final maxLeft = math.max(_margin, size.width - child.width - _margin);
    final left = (anchor.right - _margin - child.width).clamp(_margin, maxLeft);
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_MenuPosition old) => old.anchor != anchor || old.safe != safe;
}
