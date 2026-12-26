import 'package:app_kit/app_kit.dart';
import 'package:flutter/widgets.dart';

import '../../dashcam/set_sys.dart';

/// "Speed alert  On/Off >" and its page.
class SpeedAlertRow extends StatelessWidget {
  const SpeedAlertRow({super.key, required this.setSys, required this.orientation});

  static const _maxInput = 300;

  final SettingsController<SetSys> setSys;
  final ValueNotifier<ViewOrientation> orientation;

  @override
  Widget build(BuildContext context) => PageRow(
        title: context.tr('speed.title'),
        value: context.tr(setSys.value.speedAlert ? 'speed.on' : 'speed.off'),
        listenable: setSys,
        children: _page,
      );

  List<Widget> _page(BuildContext context) {
    final s = setSys.value;
    final unit = s.speedUnit == SpeedUnit.kmh ? 'km/h' : 'mph';
    final invalid = s.speedMin > 0 && s.speedMax > 0 && s.speedMin >= s.speedMax;

    return [
      SettingsSection(
        topGap: 4,
        children: [
          SwitchRow(
            title: context.tr('speed.enable'),
            value: s.speedAlert,
            onChanged: (v) => setSys.update((s) => s.copyWith(speedAlert: v)),
          ),
        ],
      ),
      Dimmed(
        enabled: s.speedAlert,
        child: SettingsSection(
          children: [
            NumberRow(
              title: context.tr('speed.max'),
              value: s.speedMax,
              unit: unit,
              onTap: () => _edit(context, 'speed.max', unit, s.speedMax,
                  (s, v) => s.withSpeedMax(v)),
            ),
            NumberRow(
              title: context.tr('speed.min'),
              value: s.speedMin,
              unit: unit,
              enabled: s.isHighway,
              onTap: () => _edit(context, 'speed.min', unit, s.speedMin,
                  (s, v) => s.withSpeedMin(v)),
            ),
          ],
        ),
      ),
      if (!s.isHighway) FooterText(context.tr('speed.minHighwayOnly')),
      if (invalid) FooterText(context.tr('speed.minTooHigh')),
      FooterText(context.tr('speed.zeroHint')),
    ];
  }

  Future<void> _edit(
    BuildContext context,
    String titleKey,
    String unit,
    int current,
    SetSys Function(SetSys, int?) apply,
  ) async {
    final result = await showNumberPad(
      context: context,
      orientation: orientation,
      title: context.tr(titleKey),
      unit: unit,
      initial: current,
      max: _maxInput,
    );
    // An empty box means "back to the default".
    if (result != null) await setSys.update((s) => apply(s, result.value));
  }
}
