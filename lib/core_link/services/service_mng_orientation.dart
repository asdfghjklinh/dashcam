// File: lib/core_link/services/service_mng_orientation.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:dashcam/app/settings/provider_settings.dart';

class ServiceMngOrientation extends ChangeNotifier {
  final ProviderSettings settings;
  StreamSubscription<AccelerometerEvent>? _subscription;

  int _quarterTurns = 0;
  AppScreenOrientation? _lastOrientation;

  int get quarterTurns => _quarterTurns;

  ServiceMngOrientation({required this.settings}) {
    _lastOrientation = settings.screenOrientation;
    _applyOrientationMode(settings.screenOrientation);
    settings.addListener(_onSettingsChanged);
    _startListening();
  }

  void _onSettingsChanged() {
    final current = settings.screenOrientation;
    if (current == _lastOrientation) return;
    _lastOrientation = current;
    _applyOrientationMode(current);
  }

  void _applyOrientationMode(AppScreenOrientation orientation) {
    if (orientation == AppScreenOrientation.portrait) {
      if (_quarterTurns != 0) {
        _quarterTurns = 0;
        notifyListeners();
      }
    } else if (orientation == AppScreenOrientation.landscape) {
      if (_quarterTurns != 1 && _quarterTurns != 3) {
        _quarterTurns = 1;
        notifyListeners();
      }
    }
  }

  void _startListening() {
    _subscription?.cancel();
    _subscription = accelerometerEventStream().listen((AccelerometerEvent event) {
      final orientation = settings.screenOrientation;

      // Khi cài đặt Dọc: không dùng cảm biến, không vẽ lại
      if (orientation == AppScreenOrientation.portrait) return;

      int? detected;
      if (event.x > 6.0) {
        detected = 1; // Ngang trái
      } else if (event.x < -6.0) {
        detected = 3; // Ngang phải
      } else if (event.y > 6.0) {
        detected = 0; // Dọc đúng
      } else if (event.y < -6.0) {
        detected = 2; // Dọc ngược
      }

      if (detected == null) return;

      if (orientation == AppScreenOrientation.landscape) {
        // Chỉ vẽ lại khi đổi giữa Ngang trái (1) và Ngang phải (3); bỏ qua Dọc
        if ((detected == 1 || detected == 3) && detected != _quarterTurns) {
          _quarterTurns = detected;
          notifyListeners();
        }
        return;
      }

      // Tự động: vẽ lại khi chuyển theo 3 hướng Ngang trái (1), Dọc đúng (0), Ngang phải (3)
      if ((detected == 0 || detected == 1 || detected == 3) &&
          detected != _quarterTurns) {
        _quarterTurns = detected;
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    settings.removeListener(_onSettingsChanged);
    _subscription?.cancel();
    super.dispose();
  }
}

class OrientationScope extends InheritedNotifier<ServiceMngOrientation> {
  const OrientationScope({
    super.key,
    required ServiceMngOrientation service,
    required super.child,
  }) : super(notifier: service);

  static ServiceMngOrientation of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<OrientationScope>();
    assert(scope != null, 'Không tìm thấy OrientationScope trong cây widget');
    return scope!.notifier!;
  }
}