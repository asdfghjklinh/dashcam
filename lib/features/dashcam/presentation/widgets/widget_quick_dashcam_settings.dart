// File: lib/features/dashcam/presentation/widgets/widget_quick_dashcam_settings.dart

import 'package:flutter/material.dart';
import '../../../settings/providers/provider_settings.dart';

class WidgetQuickDashcamSettings extends StatelessWidget {
  const WidgetQuickDashcamSettings({super.key});

  static void show(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const WidgetQuickDashcamSettings(),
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
                  title: const Text('Nhận diện xe phía trước', style: TextStyle(color: Colors.white)),
                  value: settings.frontVehicleDetection,
                  onChanged: settings.setFrontVehicleDetection,
                ),
                SwitchListTile(
                  title: const Text('Đo khoảng cách xe phía trước', style: TextStyle(color: Colors.white)),
                  value: settings.distanceMeasurement,
                  onChanged: settings.setDistanceMeasurement,
                ),
                SwitchListTile(
                  title: const Text('Cảnh báo khoảng cách an toàn', style: TextStyle(color: Colors.white)),
                  value: settings.safetyDistanceAlert,
                  onChanged: settings.setSafetyDistanceAlert,
                ),
                if (settings.safetyDistanceAlert) ...[
                  SwitchListTile(
                    title: const Text('Cảnh báo trên màn hình', style: TextStyle(color: Colors.white70)),
                    value: settings.screenAlert,
                    onChanged: settings.setScreenAlert,
                  ),
                  SwitchListTile(
                    title: const Text('Cảnh báo âm thanh', style: TextStyle(color: Colors.white70)),
                    value: settings.soundAlert,
                    onChanged: settings.setSoundAlert,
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