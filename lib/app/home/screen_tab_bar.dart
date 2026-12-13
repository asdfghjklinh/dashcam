// File: lib/app/home/screen_tab_bar.dart

import 'package:flutter/material.dart';
import 'package:dashcam/core_link/services/service_mng_orientation.dart';
import 'package:dashcam/app/home/screen_home.dart';
import 'package:dashcam/app/premium/screen_premium.dart';
import 'package:dashcam/app/settings/screen_settings.dart';
import 'package:dashcam/app/gallery/screen_gallery.dart';

class ScreenTabBar extends StatefulWidget {
  const ScreenTabBar({super.key});

  @override
  State<ScreenTabBar> createState() => _ScreenTabBarState();
}

class _ScreenTabBarState extends State<ScreenTabBar> {
  int _currentIndex = 0;

  final List<Widget> _screens = const [
    ScreenHome(),
    ScreenGallery(),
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
                  Icon(Icons.video_collection),
                  SizedBox(height: 2),
                  Text('Gallery', style: TextStyle(fontSize: 11)),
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