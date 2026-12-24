import 'package:cupertino_ui/cupertino_ui.dart';

/// Layout metrics. Header and row text share the same left edge:
/// [kSectionMargin] + [kRowPadding].
const double kSectionMargin = 16;
const double kRowPadding = 16;
const double kSectionHeaderFontSize = 17;

/// Width reserved for the checkmark, so all option labels line up.
const double kCheckmarkWidth = 28;

/// iOS "inset grouped" section with full control over its insets.
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    this.title,
    this.separatorIndent = kRowPadding,
    this.topGap = 22,
    required this.children,
  });

  final String? title;
  final double separatorIndent;
  final double topGap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final card = CupertinoDynamicColor.resolve(
        CupertinoColors.secondarySystemGroupedBackground, context);
    final separator = CupertinoDynamicColor.resolve(CupertinoColors.separator, context);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title case final title?)
          Padding(
            padding: EdgeInsets.fromLTRB(
                kSectionMargin + kRowPadding, topGap, kSectionMargin + kRowPadding, 8),
            child: Text(
              title,
              style: CupertinoTheme.of(context).textTheme.textStyle.copyWith(
                    fontSize: kSectionHeaderFontSize,
                    fontWeight: FontWeight.w600,
                    color: CupertinoDynamicColor.resolve(CupertinoColors.systemBlue, context),
                  ),
            ),
          )
        else
          SizedBox(height: topGap),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: kSectionMargin),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ColoredBox(
              color: card,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, child) in children.indexed) ...[
                    if (i > 0)
                      Container(
                        height: hairline,
                        margin: EdgeInsets.only(left: separatorIndent),
                        color: separator,
                      ),
                    child,
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Base of every row: 44pt minimum height and iOS press highlight.
class SettingsRow extends StatefulWidget {
  const SettingsRow({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<SettingsRow> createState() => _SettingsRowState();
}

class _SettingsRowState extends State<SettingsRow> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (mounted) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final tappable = widget.onTap != null;
    return Semantics(
      button: tappable,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: tappable ? (_) => _setPressed(true) : null,
        onTapUp: tappable ? (_) => _setPressed(false) : null,
        onTapCancel: tappable ? () => _setPressed(false) : null,
        child: ColoredBox(
          color: _pressed
              ? CupertinoDynamicColor.resolve(CupertinoColors.systemFill, context)
              : const Color(0x00000000),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: kRowPadding, vertical: 9),
              child: DefaultTextStyle(
                style: CupertinoTheme.of(context).textTheme.textStyle,
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A selectable option: checkmark in front and bold when selected.
class OptionRow extends StatelessWidget {
  const OptionRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        child: SettingsRow(
          onTap: onTap,
          child: Row(
            children: [
              SizedBox(
                width: kCheckmarkWidth,
                child: selected
                    ? Icon(CupertinoIcons.checkmark,
                        size: 18, color: CupertinoTheme.of(context).primaryColor)
                    : null,
              ),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w400),
                ),
              ),
            ],
          ),
        ),
      );
}
