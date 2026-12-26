import 'package:cupertino_ui/cupertino_ui.dart';

import '../orientation/view_orientation.dart';
import '../settings/wire_enum.dart';
import '../shell/content_navigator.dart';
import 'form_rows.dart';
import 'option_sheet.dart';
import 'page_row.dart';
import 'popup_menu.dart';
import 'settings_footer.dart';
import 'settings_section.dart';
import 'value_line.dart';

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
                Text(labelOf(value), style: TextStyle(fontSize: 13, color: secondaryColor(context))),
              ],
            ),
          ),
          Icon(CupertinoIcons.chevron_right, size: 16, color: secondaryColor(context)),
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
  Widget buildContent(BuildContext context) => ValueLine(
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
  Widget buildContent(BuildContext context) => ValueLine(
        title: title,
        value: labelOf(value),
        icon: CupertinoIcons.chevron_right,
      );

  /// The options page is a [ContentPage] like any other.
  @override
  void handleTap(BuildContext context) {
    pushContentPage<void>(
      context,
      (_) => ContentPage(title: title, listenable: listenable, children: _page),
    );
  }

  List<Widget> _page(BuildContext context) {
    final selected = read();
    final enabled = isEnabled?.call() ?? true;
    return [
      Dimmed(
        enabled: enabled,
        child: SettingsSection(
          topGap: 4,
          separatorIndent: kRowPadding + kCheckmarkWidth,
          children: [
            for (final option in values)
              OptionRow(
                label: labelOf(option),
                selected: option == selected,
                onTap: () {
                  onChanged(option);
                  if (popOnSelect) Navigator.of(context).pop();
                },
              ),
          ],
        ),
      ),
      ...?footer?.call(selected),
    ];
  }
}
