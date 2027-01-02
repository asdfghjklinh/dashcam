import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:z_debug/debug_provider.dart';
import 'package:z_debug/debug_screen.dart';

import 'dashcam/dashcam_controller.dart';
import 'dashcam/set_sys.dart';
import 'features/gallery/gallery_tab.dart';
import 'features/home/home_tab.dart';
import 'features/premium/premium_tab.dart';
import 'features/settings/settings_tab.dart';
import 'features/speed/speed_alert_overlay.dart';
import 'media/gallery_prefs.dart';
import 'media/video_library.dart';
import 'store_link.dart';
import 'strings.dart';

class DashcamApp extends StatelessWidget {
  const DashcamApp({
    super.key,
    required this.setApp,
    required this.setSys,
    required this.orientation,
    required this.dashcam,
    required this.library,
    required this.galleryPrefs,
  });

  final SettingsController<SetApp> setApp;
  final SettingsController<SetSys> setSys;
  final OrientationController orientation;
  final DashcamController dashcam;
  final VideoLibrary library;
  final SettingsController<GalleryPrefs> galleryPrefs;

  @override
  Widget build(BuildContext context) => KitApp(
        title: setSys.value.appName,
        setApp: setApp,
        strings: appStrings,
        overlay: SpeedAlertOverlay(alert: dashcam.speedAlert, orientation: orientation),
        home: _DashcamRoot(app: this),
      );
}

/// Owns the camera session lifecycle and declares the tabs.
class _DashcamRoot extends StatefulWidget {
  const _DashcamRoot({required this.app});

  final DashcamApp app;

  @override
  State<_DashcamRoot> createState() => _DashcamRootState();
}

class _DashcamRootState extends State<_DashcamRoot> {
  late final AppLifecycleListener _lifecycle;
  bool _started = false;
  int _tab = 0;

  final _updates = UpdateChecker(currentVersion: currentAppVersion);

  DashcamApp get app => widget.app;

  /// In the same order as the tabs below.
  static final _screens = [
    'home',
    if (kDebugLogFile) 'debug',
    'gallery',
    'premium',
    'settings',
  ];

  void _logScreen(int index) => Analytics.instance.logScreen(_screens[index]);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => app.dashcam.start(), // idempotent on the native side
      onHide: () => app.dashcam.appHidden(),
    );
    _logScreen(0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Native needs the resolved language to draw the video overlay.
    app.dashcam.setLanguage(Localizations.localeOf(context).languageCode);
    if (!_started) {
      _started = true;
      app.dashcam.start();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppUpdateGate(
        checker: _updates,
        orientation: app.orientation,
        openStore: openStore,
        // A forced update must never cover the stop button.
        busy: app.dashcam,
        isBusy: () => app.dashcam.isRecording || app.dashcam.isBusy,
        // The camera rests behind a forced update.
        onBlockingChanged: (blocked) =>
            app.dashcam.setHomeVisible(!blocked && _tab == 0),
        child: _buildShell(),
      );

  static const _appIcon = 'assets/icon/icon_1024x1024_rim_highlight_3.png';

  /// The source icon is square, so the corners are rounded here as iOS does.
  Widget _titleIcon() => ClipRRect(
        borderRadius: BorderRadius.circular(kShellTitleIconSize * 0.225),
        child: Image.asset(
          _appIcon,
          // Decoded at screen size, not as 1024x1024 in memory.
          cacheWidth: (kShellTitleIconSize * MediaQuery.devicePixelRatioOf(context)).round(),
          filterQuality: FilterQuality.medium,
          excludeFromSemantics: true,
        ),
      );

  Widget _buildShell() => AppShell(
        orientation: app.orientation,
        titleIcon: _titleIcon(),
        // Home is always the first tab; elsewhere the camera can rest.
        onTabChanged: (index) {
          _tab = index;
          app.dashcam.setHomeVisible(index == 0);
          _logScreen(index);
        },
        tabs: [
          ShellTab(
            icon: CupertinoIcons.video_camera,
            activeIcon: CupertinoIcons.video_camera_solid,
            label: (c) => c.tr('tab.home'),
            title: (_) => app.setSys.value.appName,
            forceDark: true,
            rotatesContent: false,
            builder: (_) => HomeTab(dashcam: app.dashcam, orientation: app.orientation),
          ),
          if (kDebugLogFile)
            ShellTab(
              icon: CupertinoIcons.book,
              activeIcon: CupertinoIcons.book_solid,
              label: (c) => c.tr('tab.zDebug'),
              builder: (_) => const ZDebugSection(),
            ),
          ShellTab(
            icon: CupertinoIcons.photo_on_rectangle,
            activeIcon: CupertinoIcons.photo_fill_on_rectangle_fill,
            label: (c) => c.tr('tab.gallery'),
            builder: (_) => GalleryTab(
              library: app.library,
              prefs: app.galleryPrefs,
              orientation: app.orientation,
              dashcam: app.dashcam,
            ),
          ),
          ShellTab(
            icon: CupertinoIcons.star,
            activeIcon: CupertinoIcons.star_fill,
            label: (c) => c.tr('tab.premium'),
            builder: (_) => const PremiumTab(),
          ),
          ShellTab(
            icon: CupertinoIcons.gear_alt,
            activeIcon: CupertinoIcons.gear_alt_fill,
            label: (c) => c.tr('tab.settings'),
            builder: (_) => SettingsTab(
              setApp: app.setApp,
              setSys: app.setSys,
              orientation: app.orientation,
              dashcam: app.dashcam,
            ),
          ),
        ],
      );
}
