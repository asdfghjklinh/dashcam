// File: lib/core_link/app_mng.dart

import 'dart:ui';

import 'package:flutter/material.dart';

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