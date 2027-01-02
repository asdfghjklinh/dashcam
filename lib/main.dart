import 'package:app_kit/app_kit.dart';
import 'package:app_kit_firebase/app_kit_firebase.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';

import 'app.dart';
import 'dashcam/alert_player.dart';
import 'dashcam/camera_bridge.dart';
import 'dashcam/dashcam_analytics.dart';
import 'dashcam/dashcam_controller.dart';
import 'dashcam/recording_store.dart';
import 'dashcam/set_sys.dart';
import 'media/gallery_prefs.dart';
import 'media/media_reader.dart';
import 'media/video_library.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  // The native splash screen stays until everything below is ready.
  FlutterNativeSplash.preserve(widgetsBinding: binding);
  await OrientationController.lockInterfaceToPortrait();

  final setApp = SetApp.controller();
  final setSys = SetSys.controller();
  final galleryPrefs = GalleryPrefs.controller();
  await Future.wait([
    setApp.load(),
    setSys.load(),
    galleryPrefs.load(),
    useFirebaseAnalytics(),
    // Add new remote variables and their defaults here.
    useFirebaseRemoteConfig(defaults: const {
      AppUpdateKeys.ios: '',
      AppUpdateKeys.android: '',
    }),
  ]);

  final bridge = MethodChannelCameraBridge();
  final orientation = OrientationController(
    setApp,
    native: bridge.events.expand(
      (e) => e is ViewOrientationChanged ? [e.orientation] : const <ViewOrientation>[],
    ),
  );
  final recordings = RecordingStore();
  final analytics = DashcamAnalytics(
    analytics: Analytics.instance,
    recordingsFolder: () async => (await recordings.directory()).path,
  )
    ..recoverPending()
    ..settingsChanged(setSys.value);
  setSys.addListener(() => analytics.settingsChanged(setSys.value));
  final dashcam = DashcamController(
    bridge: bridge,
    alerts: AssetAlertPlayer(),
    recordings: recordings,
    setApp: setApp,
    setSys: setSys,
    analytics: analytics,
  );

  final library = VideoLibrary(
    store: recordings,
    reader: FileMediaReader(),
    recordingPath: () => dashcam.activeRecordingPath,
  );

  // The splash goes away as soon as the first Flutter frame can be drawn.
  FlutterNativeSplash.remove();

  runApp(DashcamApp(
    setApp: setApp,
    setSys: setSys,
    orientation: orientation,
    dashcam: dashcam,
    library: library,
    galleryPrefs: galleryPrefs,
  ));
}
