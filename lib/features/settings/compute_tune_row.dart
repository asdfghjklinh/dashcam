import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

import '../../dashcam/camera_bridge.dart';
import '../../dashcam/dashcam_controller.dart';

/// "Auto-select CPU/GPU  Done/Not set >" and its page.
class ComputeTuneRow extends StatelessWidget {
  const ComputeTuneRow({super.key, required this.dashcam});

  final DashcamController dashcam;

  @override
  Widget build(BuildContext context) => PageRow(
        title: context.tr('compute.title'),
        value: context.tr(dashcam.computeTuned ? 'compute.done' : 'compute.notSet'),
        listenable: Listenable.merge([dashcam, dashcam.computeTune]),
        children: _page,
      );

  List<Widget> _page(BuildContext context) {
    final progress = dashcam.computeTune.value;
    final running = dashcam.isTuningCompute;

    return [
      FooterText(context.tr('compute.intro')),
      FooterText(context.tr('compute.cost')),
      SettingsSection(
        children: [
          ButtonRow(
            title: context.tr('compute.start'),
            onPressed: running ? null : dashcam.startComputeTune,
          ),
          if (running)
            ButtonRow(
              title: context.tr('common.cancel'),
              color: CupertinoColors.systemRed,
              onPressed: dashcam.cancelComputeTune,
            ),
        ],
      ),
      if (progress != null) ..._progress(context, progress),
    ];
  }

  List<Widget> _progress(BuildContext context, ComputeTuneProgress p) {
    String ms(double? v) => v == null ? '–' : '${v.toStringAsFixed(1)} ms';

    return [
      SettingsSection(
        children: [
          SettingsRow(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(context.tr('compute.state.${p.state.name}'))),
                    Text('${p.percent}%'),
                  ],
                ),
                const SizedBox(height: 8),
                _ProgressBar(percent: p.percent),
                if (p.choice case final choice?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      context
                          .tr(p.state == ComputeTuneState.done
                              ? 'compute.selected'
                              : 'compute.measuring')
                          .replaceAll('{choice}', choice),
                    ),
                  ),
              ],
            ),
          ),
          for (final r in p.results)
            SettingsRow(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      r.choice,
                      style: TextStyle(
                          fontWeight: r.choice == p.choice ? FontWeight.w700 : FontWeight.w400),
                    ),
                  ),
                  Text('${ms(r.medianMs)} · CPU ${ms(r.cpuMs)}',
                      style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
        ],
      ),
      if (p.reason case final reason?) FooterText(reason),
    ];
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.percent});

  final int percent;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          height: 6,
          child: ColoredBox(
            color: CupertinoDynamicColor.resolve(CupertinoColors.systemFill, context),
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: percent / 100,
              child: ColoredBox(color: CupertinoTheme.of(context).primaryColor),
            ),
          ),
        ),
      );
}
