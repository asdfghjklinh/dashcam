import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

import '../../dashcam/camera_bridge.dart';
import '../../dashcam/compute_choice.dart';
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
            title: context.tr(dashcam.computeTuned ? 'compute.rerun' : 'compute.start'),
            onPressed: running ? null : dashcam.startComputeTune,
          ),
          if (running)
            ButtonRow(
              title: context.tr('common.cancel'),
              color: CupertinoColors.systemRed,
              onPressed: dashcam.cancelComputeTune,
            ),
          if (dashcam.savedCompute case final saved?) _SavedComputeRows(saved: saved),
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

/// "OS version" row; tapping it reveals the saved compute unit.
class _SavedComputeRows extends StatefulWidget {
  const _SavedComputeRows({required this.saved});

  final SavedCompute saved;

  @override
  State<_SavedComputeRows> createState() => _SavedComputeRowsState();
}

class _SavedComputeRowsState extends State<_SavedComputeRows> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final gray = CupertinoDynamicColor.resolve(CupertinoColors.secondaryLabel, context);

    Widget line(String titleKey, String value, [IconData? icon]) => Row(
          children: [
            Expanded(child: Text(context.tr(titleKey))),
            const SizedBox(width: 8),
            Flexible(
              child: Text(value, textAlign: TextAlign.end, style: TextStyle(color: gray)),
            ),
            if (icon != null) ...[const SizedBox(width: 6), Icon(icon, size: 16, color: gray)],
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsRow(
          onTap: () => setState(() => _open = !_open),
          child: line('compute.os', widget.saved.os,
              _open ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down),
        ),
        if (_open) SettingsRow(child: line('compute.choice', widget.saved.choice)),
      ],
    );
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
