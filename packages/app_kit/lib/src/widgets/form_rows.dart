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

/// Title, a number box and its unit. Tapping the box calls [onTap].
class NumberRow extends StatelessWidget {
  const NumberRow({
    super.key,
    required this.title,
    required this.value,
    required this.unit,
    required this.onTap,
    this.enabled = true,
  });

  final String title;
  final int value;
  final String unit;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Dimmed(
        enabled: enabled,
        child: SettingsRow(
          onTap: onTap,
          child: Row(
            children: [
              Expanded(child: Text(title, maxLines: 3)),
              const SizedBox(width: 8),
              Container(
                width: 72,
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                decoration: BoxDecoration(
                  color: CupertinoDynamicColor.resolve(CupertinoColors.tertiarySystemFill, context),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('$value', textAlign: TextAlign.end),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 44,
                child: Text(unit, style: TextStyle(color: secondaryColor(context))),
              ),
            ],
          ),
        ),
      );
}
