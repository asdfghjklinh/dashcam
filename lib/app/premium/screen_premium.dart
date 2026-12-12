// File: lib/app/premium/screen_premium.dart

import 'package:flutter/material.dart';
import 'package:dashcam/core_link/services/service_mng_orientation.dart';
import '../../core_link/iap/service_iap.dart';

class ScreenPremium extends StatelessWidget {
  const ScreenPremium({super.key});

  @override
  Widget build(BuildContext context) {
    final quarterTurns = OrientationScope.of(context).quarterTurns;

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'Premium',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
        ),
      ),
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