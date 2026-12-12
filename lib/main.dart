// File: lib/main.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dashcam/core/services/service_orientation.dart';
import 'package:dashcam/features/settings/providers/provider_settings.dart';
import 'features/dashcam/presentation/screens/screen_main_tab.dart';
import 'package:dashcam/z_debug/debug_provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DebugProvider.instance.init();
  zLog('Main đã chạy');

  // Khóa Flutter UI luôn ở chế độ Portrait
  // UI sẽ xoay các icon/nội dung bên trong bằng RotatedBox/AnimatedRotation
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  final settings = ProviderSettings();
  await settings.loadSettings();
  final orientationService = ServiceOrientation(settings: settings);

  runApp(
    SettingsScope(
      settings: settings,
      child: OrientationScope(
        service: orientationService,
        child: const DashcamApp(),
      ),
    ),
  );
}

class DashcamApp extends StatelessWidget {
  const DashcamApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Dashcam App',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.light().copyWith(
        scaffoldBackgroundColor: Colors.black,
      ),
      home: const ScreenMainTab(),
    );
  }
}