import 'package:cupertino_ui/cupertino_ui.dart';

/// A navigation stack that lives between the app bar and the tab bar.
class ContentNavigator extends StatelessWidget {
  const ContentNavigator({
    super.key,
    required this.navigatorKey,
    required this.active,
    required this.background,
    required this.builder,
  });

  final GlobalKey<NavigatorState> navigatorKey;

  /// Whether the Android back button should go to this stack.
  final bool active;
  final Color background;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => NavigatorPopHandler<Object?>(
        enabled: active,
        onPopWithResult: (_) => navigatorKey.currentState?.maybePop(),
        child: Navigator(
          key: navigatorKey,
          onGenerateRoute: (settings) => CupertinoPageRoute<void>(
            settings: settings,
            builder: (context) => ColoredBox(
              color: CupertinoDynamicColor.resolve(background, context),
              child: builder(context),
            ),
          ),
        ),
      );
}

/// Opens a child page in the content area of the current tab.
Future<T?> pushContentPage<T>(BuildContext context, WidgetBuilder builder) =>
    Navigator.of(context).push<T>(
      CupertinoPageRoute<T>(
        builder: (context) => ColoredBox(
          color: CupertinoDynamicColor.resolve(
              CupertinoColors.systemGroupedBackground, context),
          child: builder(context),
        ),
      ),
    );
