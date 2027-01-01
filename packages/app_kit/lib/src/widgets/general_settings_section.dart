import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../orientation/view_orientation.dart';
import '../settings/set_app.dart';
import '../settings/settings_controller.dart';
import 'settings_rows.dart';
import 'settings_section.dart';

/// Theme / language / orientation / font size, then the app's [extraRows]. Drop into any app's settings screen.
class GeneralSettingsSection extends StatelessWidget {
  const GeneralSettingsSection({
    super.key,
    required this.setApp,
    required this.orientation,
    this.orientationEnabled = true,
    this.extraRows = const [],
  });

  final SettingsController<SetApp> setApp;
  final ValueNotifier<ViewOrientation> orientation;

  /// false while the app has locked the orientation (e.g. recording).
  final bool orientationEnabled;

  final List<Widget> extraRows;

  @override
  Widget build(BuildContext context) {
    String label(Enum option) => context.tr('opt.${option.name}');

    return ListenableBuilder(
      listenable: setApp,
      builder: (context, _) => SettingsSection(
        title: context.tr('general.title'),
        children: [
          PickerRow<AppThemeMode>(
            title: context.tr('general.theme'),
            value: setApp.value.isDarkMode,
            values: AppThemeMode.values,
            labelOf: label,
            orientation: orientation,
            onChanged: (v) => setApp.update((s) => s.copyWith(isDarkMode: v)),
          ),
          PickerRow<AppLanguage>(
            title: context.tr('general.language'),
            value: setApp.value.isLanguage,
            values: AppLanguage.values,
            labelOf: label,
            orientation: orientation,
            onChanged: (v) => setApp.update((s) => s.copyWith(isLanguage: v)),
          ),
          PickerRow<OrientationMode>(
            title: context.tr('general.orientation'),
            value: setApp.value.orientation,
            values: OrientationMode.values,
            labelOf: label,
            orientation: orientation,
            enabled: orientationEnabled,
            onChanged: (v) => setApp.update((s) => s.copyWith(orientation: v)),
          ),
          NavigationLinkRow<AppFontSize>(
            title: context.tr('general.fontSize'),
            read: () => setApp.value.isFontSize,
            listenable: setApp,
            values: AppFontSize.values,
            labelOf: (v) => context.tr('font.${v.name}'),
            onChanged: (v) => setApp.update((s) => s.copyWith(isFontSize: v)),
          ),
          ...extraRows,
        ],
      ),
    );
  }
}
