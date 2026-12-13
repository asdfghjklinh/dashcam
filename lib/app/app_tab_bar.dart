// File: lib/app/my_tab_bar.dart

import 'package:dashcam/app/settings/app_mng.dart';
import 'package:flutter/material.dart';
import 'package:dashcam/core_link/services/service_mng_orientation.dart';
import 'package:dashcam/app/home/screen_home.dart';
import 'package:dashcam/app/premium/screen_premium.dart';
import 'package:dashcam/app/settings/screen_settings.dart';
import 'package:dashcam/app/gallery/screen_gallery.dart';

class MyAppBar extends StatelessWidget implements PreferredSizeWidget {
  const MyAppBar({
    super.key,
    required this.title,
    this.height,
    this.backgroundColor,
    this.actions,
    this.leading,
  });

  final String title;
  final double? height;
  final Color? backgroundColor;
  final List<Widget>? actions;
  final Widget? leading;

  @override
  Size get preferredSize => Size.fromHeight(height ?? AppMng.appBarHeight);

  @override
  Widget build(BuildContext context) {
    // Trộn 30% xanh vào 70% trắng -> xanh nhạt đặc, không bị ảnh hưởng bởi nền phía sau
    final Color lightBlueSolid = Color.lerp(Colors.white, Colors.blue, 0.3)!;
    return AppBar(
      toolbarHeight: AppMng.appBarHeight,
      backgroundColor: backgroundColor ?? lightBlueSolid,
      elevation: 10,
      scrolledUnderElevation: 0,
      centerTitle: true,
      leading: leading,
      actions: actions,
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.black,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

class MyTabBar extends StatefulWidget {
  const MyTabBar({super.key});

  @override
  State<MyTabBar> createState() => _MyTabBarState();
}

class _MyTabBarState extends State<MyTabBar> {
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
      backgroundColor: Colors.red,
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