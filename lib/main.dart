// File: lib/main.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dashcam/core_link/services/service_mng_orientation.dart';
import 'package:dashcam/app/settings/provider_settings.dart';
import 'package:dashcam/app/app_tab_bar.dart';
import 'package:dashcam/core_link/z_debug/debug_provider.dart';
import 'package:dashcam/core_link/app_mng.dart';
import 'l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppMng.instance.init();
  await AppSet.init();
  await DebugProvider.instance.init();
  zLog('Main đã chạy');

  // Khóa Flutter UI luôn ở chế độ Portrait
  // UI sẽ xoay các icon/nội dung bên trong bằng RotatedBox/AnimatedRotation
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  final settings = ProviderSettings();
  await settings.loadSettings();
  final orientationService = ServiceMngOrientation(settings: settings);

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
    return ListenableBuilder(
      listenable: AppSet.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'Dashcam App',
          locale: AppSet.language.locale,
          themeMode: AppSet.darkMode.themeMode,
          theme: ThemeData.light().copyWith(
            scaffoldBackgroundColor: Colors.yellow,
          ),
          darkTheme: ThemeData.dark().copyWith(
            scaffoldBackgroundColor: const Color(0xFF121212),
          ),
          onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('en'),
            Locale('vi'),
          ],
          debugShowCheckedModeBanner: false,
          home: const MyTabBar(),
        );
      },
    );
  }
}