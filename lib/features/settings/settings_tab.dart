import 'package:app_kit/app_kit.dart';
import 'package:flutter/widgets.dart';

import '../../dashcam/dashcam_controller.dart';
import '../../dashcam/set_sys.dart';
import '../../store_link.dart';
import '../../support_mail.dart';
import 'compute_tune_row.dart';
import 'speed_alert_row.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.setApp,
    required this.setSys,
    required this.orientation,
    required this.dashcam,
  });

  final SettingsController<SetApp> setApp;
  final SettingsController<SetSys> setSys;
  final ValueNotifier<ViewOrientation> orientation;
  final DashcamController dashcam;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([setSys, dashcam]),
      builder: (context, _) => ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _adasSection(context),
          _recordingSection(context),
          GeneralSettingsSection(
            setApp: setApp,
            orientation: orientation,
            orientationEnabled: !dashcam.isRecording,
            extraRows: [
              // Leaving the app stops a recording, so both wait until it ends.
              Dimmed(
                enabled: !dashcam.isRecording,
                child: FeedbackRow(
                  onTap: (rowContext) => sendFeedback(
                    rowContext,
                    appName: setSys.value.appName,
                    orientation: orientation,
                  ),
                ),
              ),
              Dimmed(
                enabled: !dashcam.isRecording,
                child: const AppVersionRow(
                  currentVersion: currentAppVersion,
                  onTap: openStore,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Short lists: pop-up menu.
  Widget _picker<T extends WireEnum>(
    BuildContext context, {
    required String titleKey,
    required T value,
    required List<T> values,
    required SetSys Function(SetSys, T) apply,
    String Function(T)? labelOf,
  }) =>
      PickerRow<T>(
        title: context.tr(titleKey),
        value: value,
        values: values,
        labelOf: labelOf ?? ((v) => context.tr('opt.${v.wire}')),
        orientation: orientation,
        onChanged: (v) => setSys.update((s) => apply(s, v)),
      );

  /// Longer or explained lists: child page.
  Widget _link<T extends WireEnum>(
    BuildContext context, {
    required String titleKey,
    required T Function(SetSys) read,
    required List<T> values,
    required SetSys Function(SetSys, T) apply,
    String Function(T)? labelOf,
    bool Function()? isEnabled,
    List<SettingsFooter> Function(T)? footer,
  }) =>
      NavigationLinkRow<T>(
        title: context.tr(titleKey),
        read: () => read(setSys.value),
        listenable: Listenable.merge([setSys, dashcam]),
        values: values,
        labelOf: labelOf ?? ((v) => context.tr('opt.${v.wire}')),
        isEnabled: isEnabled,
        footer: footer,
        onChanged: (v) => setSys.update((s) => apply(s, v)),
      );

  SwitchRow _toggle(
    BuildContext context, {
    required String titleKey,
    required bool value,
    required SetSys Function(SetSys, bool) apply,
  }) =>
      SwitchRow(
        title: context.tr(titleKey),
        value: value,
        onChanged: (v) => setSys.update((s) => apply(s, v)),
      );

  /// One ADAS heading over four small cards.
  Widget _adasSection(BuildContext context) {
    final s = setSys.value;
    const gap = 10.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Vehicle ahead
        SettingsSection(
          title: context.tr('adas.title'),
          children: [
            _link(context,
                titleKey: 'adas.detectCar',
                read: (s) => s.aiDetectCar,
                values: DetectLevel.values,
                apply: (s, v) => s.withDetectCar(v)),
            _toggle(context,
                titleKey: 'adas.carBox',
                value: s.showCarBounding,
                apply: (s, v) => s.withCarBounding(v)),
            _link(context,
                titleKey: 'adas.label',
                read: (s) => s.boundingLabel,
                values: BoundingLabel.values,
                apply: (s, v) => s.withBoundingLabel(v)),
          ],
        ),
        // Lanes
        SettingsSection(
          topGap: gap,
          children: [
            _link(context,
                titleKey: 'adas.detectLane',
                read: (s) => s.aiDetectLane,
                values: DetectLevel.values,
                apply: (s, v) => s.withDetectLane(v)),
            _toggle(context,
                titleKey: 'adas.laneBox',
                value: s.showLaneBounding,
                apply: (s, v) => s.withLaneBounding(v)),
            if (s.aiDetectLane != DetectLevel.turnOff) ComputeTuneRow(dashcam: dashcam),
          ],
        ),
        // Safe distance
        SettingsSection(
          topGap: gap,
          children: [
            _toggle(context,
                titleKey: 'adas.distanceSound',
                value: s.soundDistanceAlert,
                apply: (s, v) => s.withDistanceSound(v)),
          ],
        ),
        // Speed
        SettingsSection(
          topGap: gap,
          children: [
            _picker(context,
                titleKey: 'adas.roadType',
                value: s.roadType,
                values: RoadType.values,
                apply: (s, v) => s.copyWith(roadType: v)),
            _picker(context,
                titleKey: 'rec.speedUnit',
                value: s.speedUnit,
                values: SpeedUnit.values,
                labelOf: (v) => v == SpeedUnit.kmh ? 'km/h' : 'mph',
                apply: (s, v) => s.copyWith(speedUnit: v)),
            SpeedAlertRow(setSys: setSys, orientation: orientation),
          ],
        ),
      ],
    );
  }

  Future<void> _onRecordAudio(BuildContext context, bool enabled) async {
    if (await dashcam.setRecordAudio(enabled) || !context.mounted) return;
    final open = await showConfirmDialog(
      context: context,
      orientation: orientation,
      title: context.tr('mic.title'),
      message: context.tr('mic.message'),
      confirmLabel: context.tr('mic.openSettings'),
    );
    if (open) await dashcam.openMicrophoneSettings();
  }

  Widget _recordingSection(BuildContext context) {
    final s = setSys.value;
    return SettingsSection(
      title: context.tr('rec.title'),
      children: [
        _link(context,
            titleKey: 'rec.resolution',
            read: (s) => s.resolution,
            values: VideoResolution.values,
            labelOf: (v) => v.wire,
            // Changing the capture format would break the current file.
            isEnabled: () => !dashcam.isRecording,
            footer: (_) => [
                  FooterText(context.tr('rec.resolutionFooter')),
                  const FooterImage(
                    AssetImage('assets/images/resolution_light.jpg'),
                    darkImage: AssetImage('assets/images/resolution_dark.jpg'),
                  ),
                  const FooterText('TODO: Mô tả thêm'),
                ],
            apply: (s, v) => dashcam.isRecording ? s : s.copyWith(resolution: v)),
        _link(context,
            titleKey: 'rec.performance',
            read: (s) => s.performanceMode,
            values: PerformanceMode.values,
            apply: (s, v) => s.copyWith(performanceMode: v)),
        SwitchRow(
          title: context.tr('rec.audio'),
          value: s.recordAudio,
          // The audio track cannot be added or removed mid-file.
          onChanged: dashcam.isRecording ? null : (v) => _onRecordAudio(context, v),
        ),
      ],
    );
  }
}
