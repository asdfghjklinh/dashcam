// File: lib/app/settings/app_mng.dart

import 'package:flutter/material.dart';

class AppMng {
  AppMng._();

  static double appBarHeight = kMinInteractiveDimension;

  static void init(BuildContext context) {
    appBarHeight = (MediaQuery.sizeOf(context).height * 0.05)
        .clamp(40.0, 100.0);
  }
}