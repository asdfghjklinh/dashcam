import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../orientation/oriented.dart';
import '../orientation/view_orientation.dart';

/// null: cancelled. `value == null`: go back to the default.
typedef NumberPadResult = ({int? value});

/// Dial-style keypad that rotates with the content. The system keyboard is
/// not used because it stays portrait while the interface is locked.
/// Only numbers within [min]..[max] can be confirmed, plus 0 if [allowZero].
Future<NumberPadResult?> showNumberPad({
  required BuildContext context,
  required ValueNotifier<ViewOrientation> orientation,
  required String title,
  required int initial,
  required int defaultValue,
  required int min,
  required int max,
  bool allowZero = false,
}) {
  return showGeneralDialog<NumberPadResult>(
    context: context,
    barrierDismissible: true,
    barrierLabel: context.tr('common.cancel'),
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 180),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (_, _, _) => OrientedBox(
      orientation: orientation,
      child: _NumberPad(
        title: title,
        initial: initial,
        defaultValue: defaultValue,
        min: min,
        max: max,
        allowZero: allowZero,
      ),
    ),
  );
}

const double _gap = 10;
const double _padding = 16;
const double _maxKey = 72;
const double _panelWidth = 260;

Color _resolve(BuildContext context, CupertinoDynamicColor color) =>
    CupertinoDynamicColor.resolve(color, context);

class _NumberPad extends StatefulWidget {
  const _NumberPad({
    required this.title,
    required this.initial,
    required this.defaultValue,
    required this.min,
    required this.max,
    required this.allowZero,
  });

  final String title;
  final int initial;
  final int defaultValue;
  final int min;
  final int max;
  final bool allowZero;

  @override
  State<_NumberPad> createState() => _NumberPadState();
}

class _NumberPadState extends State<_NumberPad> {
  late String _text = '${widget.initial}';

  /// The first digit replaces the old number instead of extending it.
  bool _fresh = true;

  /// What Done would store.
  int get _effective => int.tryParse(_text) ?? widget.defaultValue;

  bool _accepts(int v) =>
      (widget.allowZero && v == 0) || (v >= widget.min && v <= widget.max);

  bool get _valid => _accepts(_effective);

  void _set(String text) => setState(() {
        _text = text;
        _fresh = false;
      });

  void _digit(int digit) {
    final next = _fresh || _text == '0' ? '$digit' : '$_text$digit';
    // Below the minimum is allowed while typing ("1" on the way to "100").
    if (int.parse(next) <= widget.max) _set(next);
  }

  void _erase() {
    if (_text.isNotEmpty) _set(_text.substring(0, _text.length - 1));
  }

  void _step(int delta) {
    var next = _effective + delta;
    // Skip the gap between 0 and the minimum.
    if (!_accepts(next)) {
      if (delta > 0) {
        next = next < widget.min ? widget.min : widget.max;
      } else {
        next = next > widget.max ? widget.max : (widget.allowZero ? 0 : widget.min);
      }
    }
    _set('$next');
  }

  void _done() =>
      Navigator.of(context).pop<NumberPadResult>((value: int.tryParse(_text)));

  @override
  Widget build(BuildContext context) => SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          // Wide screens put the number beside the keys so all fit in height.
          final wide = box.maxWidth > box.maxHeight;
          final byHeight = (box.maxHeight - 2 * _padding - 3 * _gap - (wide ? 16 : 190)) / 4;
          final byWidth =
              (box.maxWidth - 2 * _padding - 2 * _gap - (wide ? _panelWidth + 24 : 32)) / 3;
          final key = math.max(40.0, math.min(_maxKey, math.min(byHeight, byWidth)));
          final keys = _keys(context, key);
          final panel = SizedBox(width: _panelWidth, child: _panel(context));

          return Center(
            child: SingleChildScrollView(
              child: Container(
                padding: const EdgeInsets.all(_padding),
                decoration: BoxDecoration(
                  color: _resolve(context, CupertinoColors.secondarySystemBackground),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: DefaultTextStyle(
                  style: CupertinoTheme.of(context).textTheme.textStyle,
                  child: wide
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [panel, const SizedBox(width: 24), keys],
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [panel, const SizedBox(height: 14), keys],
                        ),
                ),
              ),
            ),
          );
        }),
      );

  /// Title, the number between - and +, and the two actions.
  Widget _panel(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Row(
            children: [
              _round('−', 48, () => _step(-1), label: '-1'),
              const SizedBox(width: _gap),
              Expanded(
                child: Container(
                  height: 60,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _resolve(context, CupertinoColors.systemBackground),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _text,
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w700,
                      color: _valid ? null : _resolve(context, CupertinoColors.systemRed),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: _gap),
              _round('+', 48, () => _step(1), label: '+1'),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              widget.allowZero && widget.min > 0
                  ? '0, ${widget.min} – ${widget.max}'
                  : '${widget.min} – ${widget.max}',
              style: TextStyle(
                fontSize: 13,
                color: _resolve(
                    context, _valid ? CupertinoColors.secondaryLabel : CupertinoColors.systemRed),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: _action(context.tr('common.cancel'), () => Navigator.of(context).pop()),
              ),
              const SizedBox(width: _gap),
              Expanded(
                child: _action(context.tr('common.done'), _valid ? _done : null, filled: true),
              ),
            ],
          ),
        ],
      );

  Widget _keys(BuildContext context, double size) {
    Widget row(List<Widget> cells) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, cell) in cells.indexed) ...[
              if (i > 0) const SizedBox(width: _gap),
              cell,
            ],
          ],
        );
    Widget digit(int d) => _round('$d', size, () => _digit(d));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        row([digit(1), digit(2), digit(3)]),
        const SizedBox(height: _gap),
        row([digit(4), digit(5), digit(6)]),
        const SizedBox(height: _gap),
        row([digit(7), digit(8), digit(9)]),
        const SizedBox(height: _gap),
        row([SizedBox(width: size), digit(0), _round('⌫', size, _erase, label: 'delete')]),
      ],
    );
  }

  /// Grey circle, like the iOS phone keypad.
  Widget _round(String text, double size, VoidCallback onPressed, {String? label}) => Semantics(
        label: label,
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: Size.square(size),
          onPressed: onPressed,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _resolve(context, CupertinoColors.systemFill),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: size * 0.44,
                color: _resolve(context, CupertinoColors.label),
              ),
            ),
          ),
        ),
      );

  Widget _action(String text, VoidCallback? onPressed, {bool filled = false}) {
    final style = TextStyle(
      fontWeight: FontWeight.w600,
      color: onPressed == null
          ? _resolve(context, CupertinoColors.tertiaryLabel)
          : filled
              ? CupertinoColors.white
              : CupertinoTheme.of(context).primaryColor,
    );
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size.fromHeight(44),
      borderRadius: BorderRadius.circular(12),
      color: filled
          ? CupertinoTheme.of(context).primaryColor
          : _resolve(context, CupertinoColors.systemFill),
      disabledColor: _resolve(context, CupertinoColors.systemFill),
      onPressed: onPressed,
      child: Text(text, style: style),
    );
  }
}
