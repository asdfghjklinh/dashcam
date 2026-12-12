// File: lib/core_link/iap/service_iap.dart

import 'package:flutter/foundation.dart';

class ServiceIAP extends ChangeNotifier {
  static final ServiceIAP instance = ServiceIAP._internal();
  ServiceIAP._internal();

  bool _isPremium = false;
  bool get isPremium => _isPremium;

  Future<void> buyPremium() async {
    // Giả lập giao dịch In-App Purchase thành công
    await Future.delayed(const Duration(seconds: 1));
    _isPremium = true;
    notifyListeners();
  }
}