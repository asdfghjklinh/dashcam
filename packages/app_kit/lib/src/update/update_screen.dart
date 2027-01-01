import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../orientation/oriented.dart';
import '../orientation/view_orientation.dart';
import 'app_update.dart';

enum UpdateAction { update, later }

/// Forced: a full page with no way out. Optional: a card over the app.
/// Pops with an [UpdateAction] only for the optional one; a forced page stays
/// and calls [onUpdate].
class UpdateScreen extends StatelessWidget {
  const UpdateScreen({
    super.key,
    required this.decision,
    required this.orientation,
    required this.onUpdate,
  });

  final UpdateDecision decision;
  final ValueNotifier<ViewOrientation> orientation;
  final VoidCallback onUpdate;

  bool get _forced => decision.status == UpdateStatus.force;

  @override
  Widget build(BuildContext context) {
    Color resolve(Color color) => CupertinoDynamicColor.resolve(color, context);
    final background = resolve(CupertinoColors.systemBackground);

    return PopScope(
      canPop: !_forced, // also blocks the Android back button
      child: DefaultTextStyle(
        style: CupertinoTheme.of(context).textTheme.textStyle,
        child: ColoredBox(
          color: _forced ? background : const Color(0x8A000000),
          child: OrientedBox(
            orientation: orientation,
            child: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: _forced ? 440 : 360),
                    child: _forced
                        ? _content(context)
                        : DecoratedBox(
                            decoration: BoxDecoration(
                              color: background,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Stack(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(22, 28, 22, 10),
                                  child: _content(context),
                                ),
                                PositionedDirectional(
                                  top: 4,
                                  end: 4,
                                  child: CupertinoButton(
                                    padding: const EdgeInsets.all(8),
                                    onPressed: () =>
                                        Navigator.of(context).pop(UpdateAction.later),
                                    child: Icon(
                                      CupertinoIcons.xmark_circle_fill,
                                      size: 28,
                                      color: resolve(CupertinoColors.tertiaryLabel),
                                      semanticLabel: context.tr('update.later'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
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

  /// Text scrolls when space is short (landscape); the buttons stay put.
  Widget _content(BuildContext context) {
    final theme = CupertinoTheme.of(context);
    final secondary =
        CupertinoDynamicColor.resolve(CupertinoColors.secondaryLabel, context);
    final message = decision.message.isEmpty
        ? context.tr('update.defaultMessage')
        : decision.message;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: theme.primaryColor.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(CupertinoIcons.arrow_down_circle_fill,
                      size: 48, color: theme.primaryColor),
                ),
                const SizedBox(height: 16),
                Text(
                  context.tr(_forced ? 'update.forceTitle' : 'update.optionalTitle'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.textStyle
                      .copyWith(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  context
                      .tr('update.versions')
                      .replaceAll('{current}', decision.currentVersion)
                      .replaceAll('{latest}', decision.latestVersion),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.textStyle.copyWith(fontSize: 14, color: secondary),
                ),
                const SizedBox(height: 16),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.textStyle.copyWith(fontSize: 16, height: 1.4),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        SizedBox(
          width: double.infinity,
          child: CupertinoButton.filled(
            borderRadius: BorderRadius.circular(14),
            onPressed: () {
              onUpdate();
              if (!_forced) Navigator.of(context).pop(UpdateAction.update);
            },
            child: Text(context.tr('update.now')),
          ),
        ),
        if (!_forced)
          CupertinoButton(
            onPressed: () => Navigator.of(context).pop(UpdateAction.later),
            child: Text(context.tr('update.later')),
          ),
      ],
    );
  }
}
