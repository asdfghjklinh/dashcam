// File: lib/features/settings/presentation/screens/screen_settings.dart

import 'package:flutter/material.dart';
import 'package:dashcam/core/services/service_orientation.dart';
import 'package:dashcam/features/settings/providers/provider_settings.dart';
import 'package:dashcam/widgets/widget_rotated_dropdown.dart';

class ScreenSettings extends StatelessWidget {
  const ScreenSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final quarterTurns = OrientationScope.of(context).quarterTurns;
    final isLandscape = quarterTurns == 1 || quarterTurns == 3;

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'Settings',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = isLandscape ? constraints.maxHeight : constraints.maxWidth;
          final height = isLandscape ? constraints.maxWidth : constraints.maxHeight;

          return Center(
            child: RotatedBox(
              quarterTurns: quarterTurns,
              child: SizedBox(
                width: width,
                height: height,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _SectionCard(
                      title: 'Hiển thị & Ghi hình',
                      children: [
                        ListTile(
                          title: const Text('Hướng màn hình'),
                          subtitle: Text(settings.screenOrientation.label),
                          trailing: WidgetRotatedDropdown<AppScreenOrientation>(
                            value: settings.screenOrientation,
                            items: AppScreenOrientation.values,
                            labelBuilder: (opt) => opt.label,
                            quarterTurns: quarterTurns,
                            onChanged: settings.setScreenOrientation,
                          ),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          title: const Text('Độ phân giải video'),
                          subtitle: Text(settings.videoResolution.label),
                          trailing: WidgetRotatedDropdown<VideoResolutionOption>(
                            value: settings.videoResolution,
                            items: VideoResolutionOption.values,
                            labelBuilder: (res) => res.label,
                            quarterTurns: quarterTurns,
                            onChanged: settings.setVideoResolution,
                          ),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          title: const Text('Đơn vị tốc độ'),
                          subtitle: Text(
                            'Hiển thị tốc độ & khoảng cách theo ${settings.speedUnit.label}',
                          ),
                          trailing: WidgetRotatedDropdown<SpeedUnitOption>(
                            value: settings.speedUnit,
                            items: SpeedUnitOption.values,
                            labelBuilder: (unit) => unit.label,
                            quarterTurns: quarterTurns,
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
                          title: const Text('Tần suất nhận diện AI'),
                          subtitle: Text(
                            '${settings.aiDetectionFrequency.label} • Mặc định tối ưu cho quay 3–4 giờ',
                          ),
                          trailing: WidgetRotatedDropdown<AiDetectionFrequencyOption>(
                            value: settings.aiDetectionFrequency,
                            items: AiDetectionFrequencyOption.values,
                            labelBuilder: (opt) => opt.label,
                            quarterTurns: quarterTurns,
                            onChanged: settings.setAiDetectionFrequency,
                          ),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          title: const Text('Loại đường'),
                          subtitle: Text(settings.roadType.label),
                          trailing: WidgetRotatedDropdown<RoadTypeOption>(
                            value: settings.roadType,
                            items: RoadTypeOption.values,
                            labelBuilder: (opt) => opt.label,
                            quarterTurns: quarterTurns,
                            onChanged: settings.setRoadType,
                          ),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          title: const Text('Nhận diện xe phía trước'),
                          subtitle: const Text('Phát hiện phương tiện cùng làn / phía trước'),
                          value: settings.frontVehicleDetection,
                          onChanged: settings.setFrontVehicleDetection,
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          title: const Text('Đo khoảng cách xe phía trước'),
                          subtitle: Text('Ước lượng khoảng cách (${settings.distanceUnitLabel})'),
                          value: settings.distanceMeasurement,
                          onChanged: settings.setDistanceMeasurement,
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          title: const Text('Cảnh báo khoảng cách an toàn'),
                          subtitle: const Text('Thông báo khi xe phía trước quá gần'),
                          value: settings.safetyDistanceAlert,
                          onChanged: settings.setSafetyDistanceAlert,
                        ),
                        if (settings.safetyDistanceAlert) ...[
                          Container(
                            margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      'Khoảng cách cảnh báo',
                                      style: TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      '${settings.alertDistanceInCurrentUnit.toStringAsFixed(0)} ${settings.distanceUnitLabel}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: Colors.deepOrange,
                                      ),
                                    ),
                                  ],
                                ),
                                Slider(
                                  value: settings.alertDistanceInCurrentUnit.clamp(
                                    settings.minAlertDistanceInCurrentUnit,
                                    settings.maxAlertDistanceInCurrentUnit,
                                  ),
                                  min: settings.minAlertDistanceInCurrentUnit,
                                  max: settings.maxAlertDistanceInCurrentUnit,
                                  divisions: (settings.maxAlertDistanceInCurrentUnit -
                                      settings.minAlertDistanceInCurrentUnit)
                                      .round(),
                                  label:
                                  '${settings.alertDistanceInCurrentUnit.toStringAsFixed(0)} ${settings.distanceUnitLabel}',
                                  onChanged: settings.setAlertDistanceInCurrentUnit,
                                ),
                                Material(
                                  color: Colors.transparent,
                                  child: SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text('Cảnh báo trên màn hình'),
                                    value: settings.screenAlert,
                                    onChanged: settings.setScreenAlert,
                                  ),
                                ),
                                Material(
                                  color: Colors.transparent,
                                  child: SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text('Cảnh báo âm thanh'),
                                    value: settings.soundAlert,
                                    onChanged: settings.setSoundAlert,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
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