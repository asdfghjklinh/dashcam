// File: lib/features/settings/presentation/screens/screen_settings.dart

import 'package:flutter/material.dart';
import '../../providers/provider_settings.dart';

class ScreenSettings extends StatelessWidget {
  const ScreenSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0.5,
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionCard(
            title: 'Hiển thị & Ghi hình',
            children: [
              ListTile(
                title: const Text('Hướng màn hình'),
                // subtitle: Text(settings.screenOrientation.label),
                trailing: SegmentedButton<AppScreenOrientation>(
                  segments: AppScreenOrientation.values
                      .map(
                        (opt) => ButtonSegment<AppScreenOrientation>(
                      value: opt,
                      label: Text(opt.label, style: const TextStyle(fontSize: 12)),
                    ),
                  )
                      .toList(),
                  selected: {settings.screenOrientation},
                  onSelectionChanged: (set) {
                    settings.setScreenOrientation(set.first);
                  },
                ),
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('Độ phân giải video'),
                // subtitle: Text(settings.videoResolution.label),
                trailing: DropdownButton<VideoResolutionOption>(
                  value: settings.videoResolution,
                  underline: const SizedBox.shrink(),
                  items: VideoResolutionOption.values
                      .map(
                        (res) => DropdownMenuItem(
                      value: res,
                      child: Text(res.label),
                    ),
                  )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) settings.setVideoResolution(val);
                  },
                ),
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('Đơn vị tốc độ'),
                subtitle: Text('Hiển thị tốc độ & khoảng cách theo ${settings.speedUnit.label}'),
                trailing: SegmentedButton<SpeedUnitOption>(
                  segments: SpeedUnitOption.values
                      .map(
                        (unit) => ButtonSegment<SpeedUnitOption>(
                      value: unit,
                      label: Text(unit.label),
                    ),
                  )
                      .toList(),
                  selected: {settings.speedUnit},
                  onSelectionChanged: (set) {
                    settings.setSpeedUnit(set.first);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Hỗ trợ lái xe ADAS',
            children: [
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
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Cảnh báo trên màn hình'),
                        value: settings.screenAlert,
                        onChanged: settings.setScreenAlert,
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Cảnh báo âm thanh'),
                        value: settings.soundAlert,
                        onChanged: settings.setSoundAlert,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ],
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
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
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