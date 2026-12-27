import 'package:cupertino_ui/cupertino_ui.dart';

import 'settings_section.dart';
import 'value_line.dart';

/// Greys out and blocks [child] when not [enabled].
class Dimmed extends StatelessWidget {
  const Dimmed({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: !enabled,
        child: Opacity(opacity: enabled ? 1 : 0.4, child: child),
      );
}

/// Centred text button that fills a row. null [onPressed] greys it out.
class ButtonRow extends StatelessWidget {
  const ButtonRow({super.key, required this.title, required this.onPressed, this.color});

  final String title;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) => SettingsRow(
        onTap: onPressed,
        child: Center(
          heightFactor: 1,
          child: Text(
            title,
            style: TextStyle(
              color: CupertinoDynamicColor.resolve(
                onPressed == null
                    ? CupertinoColors.tertiaryLabel
                    : color ?? CupertinoTheme.of(context).primaryColor,
                context,
              ),
            ),
          ),
        ),
      );
}

/// Title, then - [number] + and the unit. The buttons call [onStep] with
/// -1 or 1; tapping anywhere else calls [onTap].
class NumberRow extends StatelessWidget {
  const NumberRow({
    super.key,
    required this.title,
    required this.value,
    required this.unit,
    required this.onTap,
    required this.onStep,
    this.enabled = true,
  });

  final String title;
  final int value;
  final String unit;
  final VoidCallback onTap;
  final ValueChanged<int> onStep;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final fill = CupertinoDynamicColor.resolve(CupertinoColors.tertiarySystemFill, context);

    Widget button(IconData icon, int delta) => Semantics(
          label: delta > 0 ? '+1' : '-1',
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size.square(32),
            onPressed: () => onStep(delta),
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
              child: Icon(icon, size: 16),
            ),
          ),
        );

    return Dimmed(
      enabled: enabled,
      child: SettingsRow(
        onTap: onTap,
        child: Row(
          children: [
            Expanded(child: Text(title, maxLines: 3)),
            const SizedBox(width: 8),
            button(CupertinoIcons.minus, -1),
            const SizedBox(width: 4),
            Container(
              width: 56,
              padding: const EdgeInsets.symmetric(vertical: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(8)),
              child: Text('$value'),
            ),
            const SizedBox(width: 4),
            button(CupertinoIcons.plus, 1),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 40),
              child: Text(unit, style: TextStyle(color: secondaryColor(context))),
            ),
          ],
        ),
      ),
    );
  }
}
