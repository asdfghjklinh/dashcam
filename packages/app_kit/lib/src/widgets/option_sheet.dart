import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../orientation/oriented.dart';
import '../orientation/view_orientation.dart';

/// iOS action sheet that opens upright for the way the phone is being held,
/// and keeps following it while open.
Future<T?> showOptionSheet<T>({
  required BuildContext context,
  required ValueNotifier<ViewOrientation> orientation,
  required String title,
  required List<T> options,
  required T selected,
  required String Function(T) labelOf,
}) {
  final cancel = context.tr('common.cancel');
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: cancel,
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 200),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (sheetContext, _, _) => OrientedBox(
      orientation: orientation,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: CupertinoActionSheet(
            title: Text(title),
            actions: [
              for (final option in options)
                CupertinoActionSheetAction(
                  isDefaultAction: option == selected,
                  onPressed: () => Navigator.of(sheetContext).pop(option),
                  child: Text(option == selected ? '✓ ${labelOf(option)}' : labelOf(option)),
                ),
            ],
            cancelButton: CupertinoActionSheetAction(
              onPressed: () => Navigator.of(sheetContext).pop(),
              child: Text(cancel),
            ),
          ),
        ),
      ),
    ),
  );
}
