import 'package:android_intent_plus/android_intent.dart';
import 'package:app_kit/app_kit.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

const supportEmail = 'aDashcam.app@gmail.com';

bool get _android => defaultTargetPlatform == TargetPlatform.android;

/// Opens a ready-written email: Gmail first, then the default mail app, and
/// as a last resort shows the address to copy.
Future<void> sendFeedback(
  BuildContext context, {
  required String appName,
  required ValueNotifier<ViewOrientation> orientation,
}) async {
  // Texts are read before the first await, while context is surely alive.
  final subject = context.tr('support.subject');
  final template = context.tr('support.body');
  final language = Localizations.localeOf(context).languageCode;

  final info = await PackageInfo.fromPlatform();
  final mail = FeedbackMail(
    to: supportEmail,
    subject: '[$appName] $subject - v${info.version}',
    body: '$template\n\n\n'
        '--------------------\n'
        'App: $appName ${info.version} (${info.buildNumber})\n'
        '${await _device()}\n'
        'Language: $language\n',
  );

  if (await _openGmail(mail)) {
    Analytics.instance.logEvent('feedback_open', {'via': 'gmail'});
  } else if (await _open(mail.mailtoUri)) {
    Analytics.instance.logEvent('feedback_open', {'via': 'default_mail'});
  } else {
    Analytics.instance.logEvent('feedback_open', {'via': 'none'});
    if (!context.mounted) return;
    final copy = await showConfirmDialog(
      context: context,
      orientation: orientation,
      title: context.tr('support.noMailTitle'),
      message: '${context.tr('support.noMailMessage')}\n$supportEmail',
      confirmLabel: context.tr('support.copy'),
    );
    if (copy) await Clipboard.setData(const ClipboardData(text: supportEmail));
  }
}

/// Model and system version, which most bug reports need.
Future<String> _device() async {
  try {
    final plugin = DeviceInfoPlugin();
    if (_android) {
      final device = await plugin.androidInfo;
      return 'Device: ${device.manufacturer} ${device.model}\n'
          'OS: Android ${device.version.release}';
    }
    final device = await plugin.iosInfo;
    return 'Device: ${device.utsname.machine}\nOS: iOS ${device.systemVersion}';
  } catch (_) {
    return 'OS: ${defaultTargetPlatform.name}';
  }
}

Future<bool> _openGmail(FeedbackMail mail) async {
  if (!_android) return _open(mail.gmailUri);
  // A link cannot name the app on Android; an intent can.
  try {
    final intent = AndroidIntent(
      action: 'android.intent.action.SENDTO',
      data: mail.mailtoUri.toString(),
      package: 'com.google.android.gm',
    );
    if (await intent.canResolveActivity() != true) return false;
    await intent.launch();
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> _open(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
