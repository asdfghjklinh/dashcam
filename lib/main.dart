import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'features/dashcam/presentation/screens/screen_main_tab.dart';
import 'features/settings/providers/provider_settings.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Khóa Flutter UI luôn ở chế độ Portrait
  // UI sẽ xoay các icon/nội dung bên trong bằng RotatedBox/AnimatedRotation
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  final settings = ProviderSettings();
  await settings.loadSettings();

  runApp(
    SettingsScope(
      settings: settings,
      child: const DashcamApp(),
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