// File: lib/app/settings/screen_settings.dart

import 'package:dashcam/core_link/app_mng.dart';
import 'package:flutter/material.dart';
import 'package:dashcam/app/app_tab_bar.dart';
import 'package:dashcam/core_link/services/service_mng_orientation.dart';
import 'package:dashcam/app/settings/provider_settings.dart';
import 'package:dashcam/core_link/widgets/widget_rotated_dropdown.dart';
import 'package:dashcam/l10n/app_localizations.dart';

class ScreenSettings extends StatelessWidget {
  const ScreenSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings = SettingsScope.of(context);
    final quarterTurns = OrientationScope.of(context).quarterTurns;

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: MyAppBar(title: 'Settings'),
      body:  RotatedBox(
        quarterTurns: quarterTurns,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _SectionCard(
              title: 'Hiển thị & Ghi hình',
              children: [
                ListenableBuilder(
                  listenable: AppSet.instance,
                  builder: (context, _) {
                    final l10n = AppLocalizations.of(context);
                    return ListTile(
                      title: Text(l10n.settingsTitle), // hoặc nhãn ngôn ngữ trong .arb của bạn
                      trailing: WidgetRotatedDropdown<AppLanguage>(
                        value: AppSet.language,
                        items: AppLanguage.values,
                        labelBuilder: (opt) => opt.label,
                        onChanged: AppSet.setLanguage,
                      ),
                    );
                  },
                ),

                ListTile(
                  title: Text(l10n.labelOrientation),
                  subtitle: Text(settings.orientation.label),
                  trailing: WidgetRotatedDropdown<AppOrientation>(
                    value: settings.orientation,
                    items: AppOrientation.values,
                    labelBuilder: (opt) => opt.label,
                    onChanged: settings.setScreenOrientation,
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('Độ phân giải video'),
                  subtitle: Text(settings.resolution.label),
                  trailing: WidgetRotatedDropdown<VideoResolution>(
                    value: settings.resolution,
                    items: VideoResolution.values,
                    labelBuilder: (res) => res.label,
                    onChanged: settings.setVideoResolution,
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('Đơn vị tốc độ'),
                  subtitle: Text(
                    'Hiển thị tốc độ & khoảng cách theo ${settings.speedUnit.label}',
                  ),
                  trailing: WidgetRotatedDropdown<SpeedUnit>(
                    value: settings.speedUnit,
                    items: SpeedUnit.values,
                    labelBuilder: (unit) => unit.label,
                    onChanged: settings.setSpeedUnit,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _SectionCard(
              title: 'Hỗ trợ lái xe ADAS',
              children: [
                ListTile(
                  title: const Text('Loại đường'),
                  subtitle: Text(settings.roadType.label),
                  trailing: WidgetRotatedDropdown<RoadType>(
                    value: settings.roadType,
                    items: RoadType.values,
                    labelBuilder: (opt) => opt.label,
                    onChanged: settings.setRoadType,
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Cảnh báo khoảng cách an toàn'),
                  subtitle: const Text('Thông báo khi xe phía trước quá gần'),
                  value: settings.soundDistanceAlert,
                  onChanged: settings.setSoundDistanceAlert,
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('Nhận diện xe phía trước'),
                  subtitle: Text(settings.aiDetectCar.labelLong),
                  trailing: WidgetRotatedDropdown<AiDetectCar>(
                    value: settings.aiDetectCar,
                    items: AiDetectCar.values,
                    labelBuilder: (opt) => opt.labelShort,
                    onChanged: settings.setAiDetectCar,
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Hiển thị khung bao quanh xe phía trước'),
                  // subtitle: const Text('Phát hiện phương tiện cùng làn / phía trước'),
                  value: settings.showCarBounding,
                  onChanged: settings.setShowCarBounding,
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('Hiển thị nhãn'),
                  // subtitle: Text(settings.aiDetectCar.labelLong),
                  trailing: WidgetRotatedDropdown<BoundingLabel>(
                    value: settings.boundingLabel,
                    items: BoundingLabel.values,
                    labelBuilder: (opt) => opt.label,
                    onChanged: settings.setBoundingLabel,
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('Nhận diện làn đường'),
                  subtitle: Text(settings.aiDetectLane.labelLong),
                  trailing: WidgetRotatedDropdown<AiDetectLane>(
                    value: settings.aiDetectLane,
                    items: AiDetectLane.values,
                    labelBuilder: (opt) => opt.labelShort,
                    onChanged: settings.setAiDetectLane,
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Hiển thị làn đường'),
                  value: settings.showLaneBounding,
                  onChanged: settings.setShowLaneBounding,
                ),
                // Container(
                //   margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                //   padding: const EdgeInsets.all(12),
                //   decoration: BoxDecoration(
                //     color: Colors.amber.withValues(alpha: 0.12),
                //     borderRadius: BorderRadius.circular(12),
                //     border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
                //   ),
                //   child: Column(
                //     crossAxisAlignment: CrossAxisAlignment.start,
                //     children: [
                //       Material(
                //         color: Colors.transparent,
                //         child: SwitchListTile(
                //           contentPadding: EdgeInsets.zero,
                //           title: const Text('Cảnh báo trên màn hình'),
                //           value: settings.showLaneBounding,
                //           onChanged: settings.setShowLaneBounding,
                //         ),
                //       ),
                //       Material(
                //         color: Colors.transparent,
                //         child: SwitchListTile(
                //           contentPadding: EdgeInsets.zero,
                //           title: const Text('Cảnh báo âm thanh'),
                //           value: settings.soundAlert,
                //           onChanged: settings.setSoundAlert,
                //         ),
                //       ),
                //     ],
                //   ),
                // ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _SectionCard({
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Colors.deepPurple,
              ),
            ),
          ),
          ...children,
        ],
      ),
    );
  }
}