import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../orientation/oriented.dart';
import '../orientation/view_orientation.dart';

/// iOS alert with Cancel and one action, upright for the viewer.
/// Returns true only when the action is chosen.
Future<bool> showConfirmDialog({
  required BuildContext context,
  required ValueNotifier<ViewOrientation> orientation,
  required String title,
  required String message,
  required String confirmLabel,
}) async {
  final cancel = context.tr('common.cancel');
  final confirmed = await showGeneralDialog<bool>(
    context: context,
    barrierLabel: cancel,
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 200),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (dialogContext, _, _) => OrientedBox(
      orientation: orientation,
      child: Center(
        child: CupertinoAlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(cancel),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ),
    ),
  );
  return confirmed ?? false;
}

/// Answer of [showDestructiveDialog].
typedef DestructiveChoice = ({bool confirmed, bool dontAskAgain});

/// iOS delete confirmation with an optional "do not ask again" tick box.
/// The tick only counts when the action is confirmed.
Future<DestructiveChoice> showDestructiveDialog({
  required BuildContext context,
  required ValueNotifier<ViewOrientation> orientation,
  required String title,
  required String message,
  required String confirmLabel,
  String? dontAskLabel,
}) async {
  final cancel = context.tr('common.cancel');
  var dontAsk = false;
  final confirmed = await showGeneralDialog<bool>(
    context: context,
    barrierLabel: cancel,
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 200),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (dialogContext, _, _) => OrientedBox(
      orientation: orientation,
      child: Center(
        child: CupertinoAlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message),
              if (dontAskLabel != null)
                StatefulBuilder(
                  builder: (context, setState) => Semantics(
                    checked: dontAsk,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => dontAsk = !dontAsk),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 2),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              dontAsk
                                  ? CupertinoIcons.checkmark_square_fill
                                  : CupertinoIcons.square,
                              size: 20,
                              color: CupertinoTheme.of(context).primaryColor,
                            ),
                            const SizedBox(width: 8),
                            Flexible(child: Text(dontAskLabel)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(cancel),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ),
    ),
  );
  final yes = confirmed ?? false;
  return (confirmed: yes, dontAskAgain: yes && dontAsk);
}
