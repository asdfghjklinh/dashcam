// File: lib/core_link/ads/widget_banner_ad.dart

import 'package:dashcam/core_link/app_mng.dart';
import 'package:flutter/material.dart';

class WidgetBannerAd extends StatelessWidget {
  final bool isPremium;
  const WidgetBannerAd({super.key, this.isPremium = false});

  @override
  Widget build(BuildContext context) {
    if (isPremium) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      height: AppMng.instance.bannerAdHeight,
      color: Colors.grey[400],
      alignment: Alignment.center,
      child: const Text(
        'banner ad',
        style: TextStyle(color: Colors.black87, fontSize: 16, fontWeight: FontWeight.w500),
      ),
    );
  }
}