import 'package:app_kit/app_kit.dart';
import 'package:flutter/widgets.dart';

import '../../dashcam/set_sys.dart';

/// "Speed alert  80-120 km/h >" and its page.
class SpeedAlertRow extends StatelessWidget {
  const SpeedAlertRow({super.key, required this.setSys, required this.orientation});

  final SettingsController<SetSys> setSys;
  final ValueNotifier<ViewOrientation> orientation;

  static String _unit(SetSys s) => s.speedUnit == SpeedUnit.kmh ? 'km/h' : 'mph';

  /// The active range: "80-120", "≤ 120", "≥ 80" or "Off".
  String _summary(BuildContext context, SetSys s) {
    final (min, max, unit) = (s.speedMin, s.speedMax, _unit(s));
    if (min > 0 && max > 0) return '$min-$max $unit';
    if (max > 0) return '≤ $max $unit';
    if (min > 0) return '≥ $min $unit';
    return context.tr('speed.off');
  }

  @override
  Widget build(BuildContext context) => PageRow(
        title: context.tr('speed.title'),
        value: _summary(context, setSys.value),
        listenable: setSys,
        children: _page,
      );

  List<Widget> _page(BuildContext context) {
    final s = setSys.value;

    return [
      ..._limit(
        context,
        key: 'max',
        on: s.maxAlertOn,
        value: s.speedMax,
        fallback: s.defaultSpeedMax,
        // Cannot be set below the minimum.
        lowest: s.speedMin,
        highest: SetSys.maxSpeedInput,
        toggle: (s, on) => s.withMaxAlert(on),
        apply: (s, v) => s.withSpeedMax(v),
        step: (s, d) => s.stepSpeedMax(d),
        topGap: 4,
      ),
      ..._limit(
        context,
        key: 'min',
        on: s.minAlertOn,
        value: s.speedMin,
        fallback: s.defaultSpeedMin,
        lowest: 0,
        // Cannot be set above an active maximum.
        highest: s.speedMax > 0 ? s.speedMax : SetSys.maxSpeedInput,
        toggle: (s, on) => s.withMinAlert(on),
        apply: (s, v) => s.withSpeedMin(v),
        step: (s, d) => s.stepSpeedMin(d),
      ),
      SettingsSection(
        children: [
          SwitchRow(
            title: context.tr('speed.smart'),
            value: s.speedAlertSmart,
            onChanged: (v) => setSys.update((s) => s.copyWith(speedAlertSmart: v)),
          ),
        ],
      ),
      FooterText(context.tr('speed.smartHint')),
    ];
  }

  /// One section: header, switch, number, and a footer saying what happens.
  List<Widget> _limit(
    BuildContext context, {
    required String key,
    required bool on,
    required int value,
    required int fallback,
    required int lowest,
    required int highest,
    required SetSys Function(SetSys, bool) toggle,
    required SetSys Function(SetSys, int?) apply,
    required SetSys Function(SetSys, int) step,
    double topGap = 22,
  }) {
    final unit = _unit(setSys.value);
    final footer = !on
        ? 'speed.${key}Off'
        : value == 0
            ? 'speed.${key}Zero'
            : 'speed.${key}On';

    return [
      SettingsSection(
        title: context.tr('speed.${key}Section'),
        topGap: topGap,
        children: [
          SwitchRow(
            title: context.tr('speed.enable'),
            value: on,
            onChanged: (v) => setSys.update((s) => toggle(s, v)),
          ),
          NumberRow(
            title: context.tr('speed.$key'),
            value: value,
            unit: unit,
            enabled: on,
            onStep: (d) => setSys.update((s) => step(s, d)),
            onTap: () async {
              final result = await showNumberPad(
                context: context,
                orientation: orientation,
                title: context.tr('speed.$key'),
                initial: value,
                defaultValue: fallback,
                min: lowest,
                max: highest,
                allowZero: true,
              );
              // An empty box means "back to the default".
              if (result != null) await setSys.update((s) => apply(s, result.value));
            },
          ),
        ],
      ),
      FooterText(context.tr(footer).replaceAll('{v}', '$value').replaceAll('{u}', unit)),
    ];
  }
}
