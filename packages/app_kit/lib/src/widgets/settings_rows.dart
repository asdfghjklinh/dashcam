import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../orientation/view_orientation.dart';
import '../settings/wire_enum.dart';
import '../shell/content_navigator.dart';
import 'option_sheet.dart';
import 'popup_menu.dart';
import 'settings_footer.dart';
import 'settings_section.dart';

Color _gray(BuildContext context) =>
    CupertinoDynamicColor.resolve(CupertinoColors.secondaryLabel, context);

/// Name on the left; gray value then icon on the far right.
class _ValueLine extends StatelessWidget {
  const _ValueLine({required this.title, required this.value, required this.icon});

  final String title;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(child: Text(title, maxLines: 3)),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.42),
              child: Text(
                value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(color: _gray(context)),
              ),
            ),
            const SizedBox(width: 6),
            Icon(icon, size: 16, color: _gray(context)),
          ],
        ),
      );
}

class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;

  /// null disables the switch.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SettingsRow(
        child: Row(
          children: [
            Expanded(child: Text(title, maxLines: 3)),
            const SizedBox(width: 8),
            CupertinoSwitch(value: value, onChanged: onChanged),
          ],
        ),
      );
}

/// Common inputs of the three "choose one" rows.
abstract class _SelectRow<T extends WireEnum> extends StatelessWidget {
  const _SelectRow({
    super.key,
    required this.title,
    required this.value,
    required this.values,
    required this.labelOf,
    required this.onChanged,
    this.enabled = true,
  });

  final String title;
  final T value;
  final List<T> values;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;
  final bool enabled;

  Widget buildContent(BuildContext context);

  void handleTap(BuildContext context);

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: enabled ? 1 : 0.4,
        // Builder gives handleTap the row's own render box as the menu anchor.
        child: Builder(
          builder: (rowContext) => SettingsRow(
            onTap: enabled ? () => handleTap(rowContext) : null,
            child: buildContent(rowContext),
          ),
        ),
      );
}

/// Value under the name; tapping opens an action sheet with a Cancel button.
class ChoiceRow<T extends WireEnum> extends _SelectRow<T> {
  const ChoiceRow({
    super.key,
    required super.title,
    required super.value,
    required super.values,
    required super.labelOf,
    required super.onChanged,
    required this.orientation,
    super.enabled,
  });

  final ValueNotifier<ViewOrientation> orientation;

  @override
  Widget buildContent(BuildContext context) => Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 3),
                Text(labelOf(value), style: TextStyle(fontSize: 13, color: _gray(context))),
              ],
            ),
          ),
          Icon(CupertinoIcons.chevron_right, size: 16, color: _gray(context)),
        ],
      );

  @override
  Future<void> handleTap(BuildContext context) async {
    final picked = await showOptionSheet<T>(
      context: context,
      orientation: orientation,
      title: title,
      options: values,
      selected: value,
      labelOf: labelOf,
    );
    if (picked != null) onChanged(picked);
  }
}

/// iOS menu-style Picker: chevrons up/down and a pop-up menu.
class PickerRow<T extends WireEnum> extends _SelectRow<T> {
  const PickerRow({
    super.key,
    required super.title,
    required super.value,
    required super.values,
    required super.labelOf,
    required super.onChanged,
    required this.orientation,
    super.enabled,
  });

  final ValueNotifier<ViewOrientation> orientation;

  @override
  Widget buildContent(BuildContext context) => _ValueLine(
        title: title,
        value: labelOf(value),
        icon: CupertinoIcons.chevron_up_chevron_down,
      );

  @override
  Future<void> handleTap(BuildContext context) async {
    final picked = await showPopupMenu<T>(
      context: context,
      orientation: orientation,
      options: values,
      selected: value,
      labelOf: labelOf,
    );
    if (picked != null) onChanged(picked);
  }
}

/// iOS `.pickerStyle(.navigationLink)`: options on a child page inside the
/// content area. The app bar and tab bar do not change.
class NavigationLinkRow<T extends WireEnum> extends _SelectRow<T> {
  NavigationLinkRow({
    super.key,
    required super.title,
    required this.read,
    required this.listenable,
    required super.values,
    required super.labelOf,
    required super.onChanged,
    this.isEnabled,
    this.footer,
    this.popOnSelect = false,
  }) : super(value: read(), enabled: isEnabled?.call() ?? true);

  /// The child page reads through these, so it never shows a stale choice.
  final ValueGetter<T> read;
  final Listenable listenable;
  final ValueGetter<bool>? isEnabled;

  /// Rebuilt whenever the selection changes; scrolls with the options.
  final List<SettingsFooter> Function(T selected)? footer;

  /// false: stay on the page until the user goes back.
  final bool popOnSelect;

  @override
  Widget buildContent(BuildContext context) => _ValueLine(
        title: title,
        value: labelOf(value),
        icon: CupertinoIcons.chevron_right,
      );

  @override
  void handleTap(BuildContext context) {
    pushContentPage<void>(context, (_) => _OptionsPage<T>(row: this));
  }
}

class _OptionsPage<T extends WireEnum> extends StatelessWidget {
  const _OptionsPage({required this.row});

  final NavigationLinkRow<T> row;

  /// Left edge of the option labels; the page title lines up with it.
  static const _labelInset = kSectionMargin + kRowPadding + kCheckmarkWidth;

  void _select(BuildContext context, T option) {
    row.onChanged(option);
    if (row.popOnSelect) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context),
          Expanded(
            child: ListenableBuilder(
              listenable: row.listenable,
              builder: (context, _) {
                final selected = row.read();
                final enabled = row.isEnabled?.call() ?? true;
                return ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    Opacity(
                      opacity: enabled ? 1 : 0.4,
                      child: SettingsSection(
                        topGap: 4,
                        separatorIndent: kRowPadding + kCheckmarkWidth,
                        children: [
                          for (final option in row.values)
                            OptionRow(
                              label: row.labelOf(option),
                              selected: option == selected,
                              onTap: enabled ? () => _select(context, option) : null,
                            ),
                        ],
                      ),
                    ),
                    ...?row.footer?.call(selected),
                  ],
                );
              },
            ),
          ),
        ],
      );

  /// Back button above the checkmark column, title above the labels.
  Widget _header(BuildContext context) => SizedBox(
        height: 52,
        child: Row(
          children: [
            Semantics(
              button: true,
              label: context.tr('common.back'),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: SizedBox(
                  width: _labelInset,
                  height: 52,
                  child: Padding(
                    padding: const EdgeInsets.only(left: kSectionMargin + kRowPadding),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Icon(
                        CupertinoIcons.chevron_left,
                        size: 22,
                        color: CupertinoTheme.of(context).primaryColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: kSectionMargin),
                child: Text(
                  row.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: CupertinoTheme.of(context).textTheme.navTitleTextStyle,
                ),
              ),
            ),
          ],
        ),
      );
}
