// lib/features/premium/presentation/screens/screen_premium.dart
import 'package:flutter/material.dart';
import '../../../../core/services/service_iap.dart';

class ScreenPremium extends StatelessWidget {
  const ScreenPremium({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Premium')),
      body: Center(
        child: ElevatedButton(
          onPressed: () async {
            await ServiceIAP.instance.buyPremium();
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Đã nâng cấp Premium! Quảng cáo đã tắt.')),
              );
            }
          },
          child: const Text('Mua gói Premium (Tắt Ads)'),
        ),
      ),
    );
  }
}