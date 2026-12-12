// File: lib/core_link/ads/service_ad.dart

import 'package:flutter/foundation.dart';

class ServiceAd {
  static final ServiceAd instance = ServiceAd._internal();
  ServiceAd._internal();

  bool _isPremium = false;
  void updatePremiumStatus(bool isPremium) {
    _isPremium = isPremium;
  }

  void loadAppOpenAd() {
    if (_isPremium) return;
    debugPrint('📢 [ServiceAd] Loading App Open Ad...');
  }

  void showAppOpenAdIfAvailable() {
    if (_isPremium) return;
    debugPrint('📢 [ServiceAd] Showing App Open Ad...');
  }

  void showInterstitialAd({required VoidCallback onDismissed}) {
    if (_isPremium) {
      onDismissed();
      return;
    }
    debugPrint('📢 [ServiceAd] Showing Interstitial Ad...');
    onDismissed();
  }

  void showRewardedAd({required Function(bool rewarded) onReward}) {
    debugPrint('📢 [ServiceAd] Showing Rewarded Ad...');
    onReward(true);
  }
}