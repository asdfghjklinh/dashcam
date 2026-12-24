import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../settings/set_app.dart';
import '../settings/settings_controller.dart';

/// CupertinoApp wired to [SetApp]: theme and language change instantly.
class KitApp extends StatelessWidget {
  const KitApp({
    super.key,
    required this.title,
    required this.setApp,
    required this.strings,
    required this.home,
  });

  final String title;
  final SettingsController<SetApp> setApp;
  final StringTables strings;
  final Widget home;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: setApp,
      builder: (context, _) => CupertinoApp(
        title: title,
        debugShowCheckedModeBanner: false,
        theme: CupertinoThemeData(brightness: setApp.value.isDarkMode.brightness),
        locale: setApp.value.isLanguage.locale,
        supportedLocales: L10nDelegate.supportedLocales,
        localizationsDelegates: [
          L10nDelegate(strings),
          ...GlobalCupertinoLocalizations.delegates,
        ],
        home: home,
      ),
    );
  }
}
