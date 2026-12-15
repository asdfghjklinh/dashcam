// File: lib/app/settings/widget_quick_settings.dart

import 'package:dashcam/core_link/widgets/widget_rotated_dropdown.dart';
import 'package:flutter/material.dart';
import 'package:dashcam/app/settings/provider_settings.dart';

class WidgetQuickSettings extends StatelessWidget {
  const WidgetQuickSettings({super.key});

  static void show(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const WidgetQuickSettings(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);

    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Cài đặt nhanh Dashcam',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  title: const Text('Hiển thị khung bao quanh xe phía trước', style: TextStyle(color: Colors.white)),
                  value: settings.showCarBounding,
                  onChanged: settings.setShowCarBounding,
                ),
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
                SwitchListTile(
                  title: const Text('Cảnh báo khoảng cách an toàn', style: TextStyle(color: Colors.white)),
                  value: settings.soundDistanceAlert,
                  onChanged: settings.setSoundDistanceAlert,
                ),
                if (settings.soundDistanceAlert) ...[
                  SwitchListTile(
                    title: const Text('Hiển thị làn đường', style: TextStyle(color: Colors.white70)),
                    value: settings.showLaneBounding,
                    onChanged: settings.setShowLaneBounding,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}