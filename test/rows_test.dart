import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(ValueNotifier<ViewOrientation> orientation, WidgetBuilder content) => CupertinoApp(
      localizationsDelegates: [
        const L10nDelegate({}),
        ...GlobalCupertinoLocalizations.delegates,
      ],
      supportedLocales: L10nDelegate.supportedLocales,
      home: AppShell(
        orientation: orientation,
        tabs: [
          ShellTab(
            icon: CupertinoIcons.gear,
            activeIcon: CupertinoIcons.gear,
            label: (_) => 'Settings',
            builder: content,
          ),
        ],
      ),
    );

void main() {
  testWidgets('rotating from a PickerRow keeps the screen', (tester) async {
    final orientation = ValueNotifier(ViewOrientation.portraitUp);
    await tester.pumpWidget(_app(
      orientation,
      (_) => ListView(children: [
        PickerRow<OrientationMode>(
          title: 'Rotate',
          value: OrientationMode.portrait,
          values: OrientationMode.values,
          labelOf: (v) => v.name,
          orientation: orientation,
          onChanged: (_) => orientation.value = ViewOrientation.landscapeLeft,
        ),
      ]),
    ));

    await tester.tap(find.text('Rotate'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('landscape'));
    await tester.pumpAndSettle();

    expect(find.text('Rotate'), findsOneWidget);
    expect(find.text('Settings'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('child page stays after selecting; viewer-left swipe goes back', (tester) async {
    final orientation = ValueNotifier(ViewOrientation.landscapeLeft);
    final unit = ValueNotifier(AppLanguage.en);
    await tester.pumpWidget(_app(
      orientation,
      (_) => ListView(children: [
        NavigationLinkRow<AppLanguage>(
          title: 'Unit',
          read: () => unit.value,
          listenable: unit,
          values: AppLanguage.values,
          labelOf: (v) => v.name,
          onChanged: (v) => unit.value = v,
        ),
      ]),
    ));

    await tester.tap(find.text('Unit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('vi'));
    await tester.pumpAndSettle();
    expect(unit.value, AppLanguage.vi);
    expect(find.byIcon(CupertinoIcons.chevron_left), findsOneWidget);

    // Turned 90 degrees: the viewer's left-to-right is screen top-to-bottom.
    final box = tester.renderObject<RenderBox>(find.byType(Navigator).last);
    final edge = box.localToGlobal(Offset(5, box.size.height / 2));
    await tester.dragFrom(edge, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.byIcon(CupertinoIcons.chevron_left), findsNothing);
  });
}
