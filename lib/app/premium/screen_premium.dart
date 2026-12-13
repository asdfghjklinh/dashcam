// File: lib/app/premium/screen_premium.dart

import 'package:flutter/material.dart';
import 'package:dashcam/app/app_tab_bar.dart';
import 'package:dashcam/core_link/services/service_mng_orientation.dart';
import 'package:dashcam/core_link/iap/service_iap.dart';

class ScreenPremium extends StatelessWidget {
  const ScreenPremium({super.key});

  @override
  Widget build(BuildContext context) {
    final quarterTurns = OrientationScope.of(context).quarterTurns;

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: MyAppBar(title: 'Premium'),
      body: Center(
        child: RotatedBox(
          quarterTurns: quarterTurns,
          child: ElevatedButton(
            onPressed: () async {
              await ServiceIAP.instance.buyPremium();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Đã nâng cấp Premium! Quảng cáo đã tắt.'),
                  ),
                );
              }
            },
            child: const Text('Mua gói Premium (Tắt Ads)'),
          ),
        ),
      ),
    );
  }
}