// File: lib/features/dashcam/presentation/screens/screen_main_tab.dart

import 'package:flutter/material.dart';
import 'package:dashcam/core/services/service_orientation.dart';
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

  final List<Widget> _screens = const [
    ScreenDashcamHome(),
    ScreenPremium(),
    ScreenSettings(),
  ];

  @override
  Widget build(BuildContext context) {
    final quarterTurns = OrientationScope.of(context).quarterTurns;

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
              quarterTurns: quarterTurns,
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
              quarterTurns: quarterTurns,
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
              quarterTurns: quarterTurns,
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