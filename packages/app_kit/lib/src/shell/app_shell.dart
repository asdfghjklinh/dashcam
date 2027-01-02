import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../orientation/oriented.dart';
import '../orientation/view_orientation.dart';
import 'content_navigator.dart';

/// iOS default heights, excluding the safe area.
const double kShellNavBarHeight = 44;
const double kShellTabBarHeight = 49;

/// Side of [AppShell.titleIcon] and its distance to the title.
const double kShellTitleIconSize = 28;
const double _titleIconGap = 8;

class ShellTab {
  const ShellTab({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.builder,
    this.title,
    this.forceDark = false,
    this.rotatesContent = true,
  });

  final IconData icon;
  final IconData activeIcon;
  final String Function(BuildContext) label;

  /// App bar title; defaults to [label].
  final String Function(BuildContext)? title;
  final WidgetBuilder builder;

  /// Dark bars and content regardless of theme (camera-style screens).
  final bool forceDark;

  /// false when the tab rotates its own overlays (e.g. a camera preview).
  final bool rotatesContent;
}

/// Fixed app bar and tab bar. Child pages open inside the content area only.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.tabs,
    required this.orientation,
    this.navBarOffset = 0,
    this.tabBarOffset = 0,
    this.onTabChanged,
    this.titleIcon,
  });

  final List<ShellTab> tabs;
  final ValueNotifier<ViewOrientation> orientation;

  /// Called when another tab is shown (not when the current one is tapped).
  final ValueChanged<int>? onTabChanged;

  /// Shown just before the title on every tab, e.g. the app icon. It is sized
  /// to [kShellTitleIconSize]; the title itself stays centred.
  final Widget? titleIcon;

  /// Added to the default heights.
  final double navBarOffset;
  final double tabBarOffset;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  /// Tabs are built on first visit, then kept alive.
  final Set<int> _visited = {0};

  late final List<GlobalKey<NavigatorState>> _navigators =
      List.generate(widget.tabs.length, (_) => GlobalKey<NavigatorState>());

  void _select(int index) {
    // Tapping the active tab returns to its first page, as on iOS.
    if (index == _index) {
      _navigators[index].currentState?.popUntil((route) => route.isFirst);
      return;
    }
    setState(() {
      _index = index;
      _visited.add(index);
    });
    widget.onTabChanged?.call(index);
  }

  @override
  Widget build(BuildContext context) {
    final base = CupertinoTheme.of(context);
    final theme = widget.tabs[_index].forceDark
        ? base.copyWith(brightness: Brightness.dark)
        : base;

    return CupertinoTheme(
      data: theme,
      child: Builder(builder: (context) {
        final dark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
          child: ColoredBox(
            color: CupertinoDynamicColor.resolve(
                CupertinoColors.secondarySystemBackground, context),
            child: DefaultTextStyle(
              style: CupertinoTheme.of(context).textTheme.textStyle,
              child: Column(
                children: [
                  _buildNavBar(context, widget.tabs[_index]),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      removeBottom: true,
                      child: IndexedStack(
                        index: _index,
                        sizing: StackFit.expand,
                        children: [
                          for (var i = 0; i < widget.tabs.length; i++)
                            _visited.contains(i) ? _buildTab(i) : const SizedBox.shrink(),
                        ],
                      ),
                    ),
                  ),
                  _buildTabBar(context),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildNavBar(BuildContext context, ShellTab tab) {
    final icon = widget.titleIcon;
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: kShellNavBarHeight + widget.navBarOffset,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                SizedBox.square(dimension: kShellTitleIconSize, child: icon),
                const SizedBox(width: _titleIconGap),
              ],
              Flexible(
                child: Text(
                  (tab.title ?? tab.label)(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CupertinoTheme.of(context).textTheme.navTitleTextStyle,
                ),
              ),
              // As wide as the icon side, so the title is exactly centred.
              if (icon != null) const SizedBox(width: kShellTitleIconSize + _titleIconGap),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTab(int i) {
    final tab = widget.tabs[i];
    final Widget content = ContentNavigator(
      navigatorKey: _navigators[i],
      active: i == _index,
      background: tab.forceDark
          ? CupertinoColors.black
          : CupertinoColors.systemGroupedBackground,
      builder: tab.builder,
    );
    // The navigator sits inside the rotation, so page slides and the back
    // swipe follow the viewer's left and right.
    return ClipRect(
      child: tab.rotatesContent
          ? OrientedBox(orientation: widget.orientation, child: content)
          : content,
    );
  }

  Widget _buildTabBar(BuildContext context) {
    final theme = CupertinoTheme.of(context);
    final inactive = CupertinoDynamicColor.resolve(CupertinoColors.inactiveGray, context);

    return SafeArea(
      top: false,
      child: SizedBox(
        height: kShellTabBarHeight + widget.tabBarOffset,
        child: Row(
          children: [
            for (var i = 0; i < widget.tabs.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == _index,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _select(i),
                    child: Center(
                      child: OrientedGlyph(
                        orientation: widget.orientation,
                        extent: kShellTabBarHeight - 3,
                        child: _tabGlyph(
                          context,
                          widget.tabs[i],
                          selected: i == _index,
                          color: i == _index ? theme.primaryColor : inactive,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tabGlyph(BuildContext context, ShellTab tab,
      {required bool selected, required Color color}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(selected ? tab.activeIcon : tab.icon, size: 26, color: color),
        Text(
          tab.label(context),
          style: CupertinoTheme.of(context).textTheme.tabLabelTextStyle.copyWith(color: color),
        ),
      ],
    );
  }
}
