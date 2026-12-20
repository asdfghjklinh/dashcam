// File: lib/core_link/app_mng.dart

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppMng {
  AppMng._();
  static final AppMng instance = AppMng._();

  static const double minAppBarHeight = kMinInteractiveDimension; // 48.0
  static const double maxAppBarHeight = kToolbarHeight; // 56.0

  static const double minBannerAdHeight = 50.0;
  static const double maxBannerAdHeight = 100.0;

  // static const double minTabBarHeight = 56.0;
  // static const double maxTabBarHeight = 96.0;

  late final double screenHeight;
  late double appBarHeight;
  late double bannerAdHeight;
  // late double tabBarHeight;

  void init() {
    final view = PlatformDispatcher.instance.views.first;
    final ratio = view.devicePixelRatio > 0 ? view.devicePixelRatio : 1.0;
    screenHeight = view.physicalSize.height / ratio;

    appBarHeight = (screenHeight * 0.06).clamp(minAppBarHeight, maxAppBarHeight);
    bannerAdHeight = (screenHeight * 0.10).clamp(minBannerAdHeight, maxBannerAdHeight);
    // tabBarHeight = (screenHeight * 0.10).clamp(minTabBarHeight, maxTabBarHeight);
  }

  void setAppBarHeight(double height) {
    appBarHeight = height.clamp(minAppBarHeight, maxAppBarHeight);
  }

  // void setTabBarHeight(double height) {
  //   tabBarHeight = height.clamp(minTabBarHeight, maxTabBarHeight);
  // }

  void setBannerAdHeight(double height) {
    if (height <= 0) {
      bannerAdHeight = 0.0;
      return;
    }
    bannerAdHeight = height.clamp(minBannerAdHeight, maxBannerAdHeight);
  }
}

enum AppLanguage {
  system,
  en,
  vi;

  String get label {
    switch (this) {
      case AppLanguage.system:  return 'System';
      case AppLanguage.en:      return 'English';
      case AppLanguage.vi:      return 'Tiếng Việt';
    }
  }
  Locale? get locale {
    switch (this) {
      case AppLanguage.system:  return null;   // Trả về null để MaterialApp tự chọn theo máy
      case AppLanguage.en:      return const Locale('en');
      case AppLanguage.vi:      return const Locale('vi');
    }
  }
  static AppLanguage fromString(String? value) {
    return AppLanguage.values.firstWhere(
          (e) => e.name == value,
      orElse: () => AppLanguage.system,
    );
  }
}

enum DarkMode {
  on,
  off,
  system;

  String get label {
    switch (this) {
      case DarkMode.on:     return 'Bật';
      case DarkMode.off:    return 'Tắt';
      case DarkMode.system: return 'Hệ thống';
    }
  }
  ThemeMode get themeMode {
    switch (this) {
      case DarkMode.on:     return ThemeMode.dark;
      case DarkMode.off:    return ThemeMode.light;
      case DarkMode.system: return ThemeMode.system;
    }
  }
  static DarkMode fromString(String? value) {
    return DarkMode.values.firstWhere(
          (e) => e.name == value,
      orElse: () => DarkMode.system,
    );
  }
}

class AppSet extends ChangeNotifier {
  AppSet._internal();
  static final AppSet instance = AppSet._internal();
  static SharedPreferences? _prefs;

  static const String _keyLanguage = 'app_set_language';
  static const String _keyDarkMode = 'app_set_dark_mode';

  AppLanguage _language = AppLanguage.system;
  DarkMode _darkMode = DarkMode.system;

  static Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
    instance._language = AppLanguage.fromString(_prefs?.getString(_keyLanguage));
    instance._darkMode = DarkMode.fromString(_prefs?.getString(_keyDarkMode));
  }

  // Getter gọi gọn: AppSet.language
  static AppLanguage get language => instance._language;
  // Cho phép gọi AppSet.darkMode và AppSet.darkMode.themeMode
  static DarkMode get darkMode => instance._darkMode;

  // Setter tương thích trực tiếp với onChanged của WidgetRotatedDropdown<AppLanguage>
  static void setLanguage(AppLanguage? value) {
    if (value == null || instance._language == value) return;
    instance._language = value;
    instance.notifyListeners(); // Đổi ngôn ngữ ngay lập tức
    _prefs?.setString(_keyLanguage, value.name);
  }
  static void setDarkMode(DarkMode? value) {
    if (value == null || instance._darkMode == value) return;
    instance._darkMode = value;
    instance.notifyListeners();
    _prefs?.setString(_keyDarkMode, value.name);
  }
}
