import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../orientation/oriented.dart';
import '../orientation/view_orientation.dart';

/// null: cancelled. `value == null`: go back to the default.
typedef NumberPadResult = ({int? value});

/// Keypad that rotates with the content. The system keyboard is not used
/// because it stays portrait while the interface is locked.
Future<NumberPadResult?> showNumberPad({
  required BuildContext context,
  required ValueNotifier<ViewOrientation> orientation,
  required String title,
  required String unit,
  required int initial,
  required int max,
}) {
  final cancel = context.tr('common.cancel');
  return showGeneralDialog<NumberPadResult>(
    context: context,
    barrierDismissible: true,
    barrierLabel: cancel,
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 180),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (_, _, _) => OrientedBox(
      orientation: orientation,
      child: _NumberPad(title: title, unit: unit, initial: initial, max: max),
    ),
  );
}

class _NumberPad extends StatefulWidget {
  const _NumberPad({
    required this.title,
    required this.unit,
    required this.initial,
    required this.max,
  });

  final String title;
  final String unit;
  final int initial;
  final int max;

  @override
  State<_NumberPad> createState() => _NumberPadState();
}

class _NumberPadState extends State<_NumberPad> {
  late String _text = '${widget.initial}';

  /// The first digit replaces the old number instead of extending it.
  bool _fresh = true;

  void _digit(int digit) {
    final next = _fresh || _text == '0' ? '$digit' : '$_text$digit';
    if (int.parse(next) > widget.max) return;
    setState(() {
      _text = next;
      _fresh = false;
    });
  }

  void _erase() => setState(() {
        if (_text.isNotEmpty) _text = _text.substring(0, _text.length - 1);
        _fresh = false;
      });

  void _done() =>
      Navigator.of(context).pop<NumberPadResult>((value: int.tryParse(_text)));

  @override
  Widget build(BuildContext context) {
    final theme = CupertinoTheme.of(context);
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          child: Container(
            width: 264,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: CupertinoDynamicColor.resolve(
                  CupertinoColors.secondarySystemBackground, context),
              borderRadius: BorderRadius.circular(14),
            ),
            child: DefaultTextStyle(
              style: theme.textTheme.textStyle,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text('${_text.isEmpty ? '–' : _text} ${widget.unit}',
                        style: const TextStyle(fontSize: 28)),
                  ),
                  for (final row in const [[1, 2, 3], [4, 5, 6], [7, 8, 9]])
                    Row(children: [for (final d in row) _key('$d', () => _digit(d))]),
                  Row(children: [
                    const Expanded(child: SizedBox.shrink()),
                    _key('0', () => _digit(0)),
                    _key('⌫', _erase),
                  ]),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      CupertinoButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(context.tr('common.cancel')),
                      ),
                      CupertinoButton(
                        onPressed: _done,
                        child: Text(context.tr('common.done'),
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _key(String label, VoidCallback onPressed) => Expanded(
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(42),
          onPressed: onPressed,
          child: Text(label, style: const TextStyle(fontSize: 22)),
        ),
      );
}
