// File: lib/features/dashcam/presentation/screens/screen_main_tab.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'screen_dashcam_home.dart';
import '../../../premium/presentation/screens/screen_premium.dart';
import '../../../settings/presentation/screens/screen_settings.dart';

class ScreenMainTab extends StatefulWidget {
  const ScreenMainTab({super.key});

  @override
  State<ScreenMainTab> createState() => _ScreenMainTabState();
}

class _ScreenMainTabState extends State<ScreenMainTab> {
  int _currentIndex = 0;
  int _quarterTurns = 0;
  StreamSubscription<AccelerometerEvent>? _accelSubscription;

  final List<Widget> _screens = const [
    ScreenDashcamHome(),
    ScreenPremium(),
    ScreenSettings(),
  ];

  @override
  void initState() {
    super.initState();
    // Lắng nghe cảm biến gia tốc thực tế của chip phần cứng
    _accelSubscription = accelerometerEventStream().listen((AccelerometerEvent event) {
      int newTurns = _quarterTurns;
      if (event.x > 6.0) {
        newTurns = 1; // Nghiêng sang trái (Landscape Left)
      } else if (event.x < -6.0) {
        newTurns = 3; // Nghiêng sang phải (Landscape Right)
      } else if (event.y > 6.0) {
        newTurns = 0; // Cầm dọc (Portrait Up)
      }

      if (newTurns != _quarterTurns && mounted) {
        setState(() => _quarterTurns = newTurns);
      }
    });
  }

  @override
  void dispose() {
    _accelSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _screens[_currentIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        backgroundColor: Colors.white,
        selectedItemColor: Colors.deepPurple,
        unselectedItemColor: Colors.grey,
        showSelectedLabels: false,
        showUnselectedLabels: false,
        onTap: (index) => setState(() => _currentIndex = index),
        items: [
          BottomNavigationBarItem(
            icon: RotatedBox(
              quarterTurns: _quarterTurns,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.home),
                  SizedBox(height: 2),
                  Text('Home', style: TextStyle(fontSize: 11)),
                ],
              ),
            ),
            label: '',
          ),
          BottomNavigationBarItem(
            icon: RotatedBox(
              quarterTurns: _quarterTurns,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shopping_cart),
                  SizedBox(height: 2),
                  Text('Premium', style: TextStyle(fontSize: 11)),
                ],
              ),
            ),
            label: '',
          ),
          BottomNavigationBarItem(
            icon: RotatedBox(
              quarterTurns: _quarterTurns,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.settings),
                  SizedBox(height: 2),
                  Text('Settings', style: TextStyle(fontSize: 11)),
                ],
              ),
            ),
            label: '',
          ),
        ],
      ),
    );
  }
}