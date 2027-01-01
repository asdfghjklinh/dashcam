import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// TODO: the number in the App Store link (App Store Connect → App Information
/// → Apple ID). Until it is set, the iOS button does nothing.
const _appStoreId = '6476042251';
/// TODO: đang xài ID của aTheftAlarm App Store để thử nghiệm

/// CFBundleShortVersionString on iOS, versionName on Android.
Future<String> currentAppVersion() async => (await PackageInfo.fromPlatform()).version;

/// Opens this app's page in the App Store or Play Store.
Future<void> openStore() async {
  final Uri uri;
  if (defaultTargetPlatform == TargetPlatform.android) {
    final id = (await PackageInfo.fromPlatform()).packageName;
    uri = Uri.https('play.google.com', '/store/apps/details', {'id': id});
  } else if (_appStoreId.isNotEmpty) {
    uri = Uri.https('apps.apple.com', '/app/id$_appStoreId');
  } else {
    debugPrint('openStore: set _appStoreId in store_link.dart');
    return;
  }
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (error, stack) {
    FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
  }
}
