// lib/features/settings/presentation/screens/screen_settings.dart
import 'package:flutter/material.dart';

class ScreenSettings extends StatelessWidget {
  const ScreenSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: const Center(child: Text('Cài đặt độ phân giải, lưu trữ...')),
    );
  }
}