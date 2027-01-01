import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../remote_config/remote_config.dart';
import '../update/app_update.dart';
import '../update/update_checker.dart';
import '../widgets/settings_section.dart';
import '../widgets/value_line.dart';

/// "Feedback & bug report".
class FeedbackRow extends StatelessWidget {
  const FeedbackRow({super.key, required this.onTap});

  /// Receives the row's context, for dialogs.
  final void Function(BuildContext context) onTap;

  @override
  Widget build(BuildContext context) => SettingsRow(
        onTap: () => onTap(context),
        child: Row(
          children: [
            Expanded(child: Text(context.tr('support.feedback'), maxLines: 3)),
            const SizedBox(width: 8),
            Icon(CupertinoIcons.envelope, size: 18, color: secondaryColor(context)),
          ],
        ),
      );
}

/// "App version a.b.c", or "Update app a.b.c → x.y.z" when the remote
/// `latest` is higher, even if the user answered "Later" to the prompt.
/// Tapping opens the store either way.
class AppVersionRow extends StatefulWidget {
  const AppVersionRow({
    super.key,
    required this.currentVersion,
    required this.onTap,
    this.updateKey,
  });

  final Future<String> Function() currentVersion;
  final VoidCallback onTap;

  /// Defaults to [AppUpdateKeys.current].
  final String? updateKey;

  @override
  State<AppVersionRow> createState() => _AppVersionRowState();
}

class _AppVersionRowState extends State<AppVersionRow> {
  late final Future<String> _version = widget.currentVersion();

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
        future: _version,
        builder: (context, snapshot) => ValueListenableBuilder(
          // New remote values change the row while it is on screen.
          valueListenable: RemoteConfig.updates,
          builder: (context, _, _) {
            final current = snapshot.data ?? '';
            final decision = evaluateUpdate(
              currentVersion: current,
              json: RemoteConfig.instance
                  .getString(widget.updateKey ?? AppUpdateKeys.current),
            );
            final outdated = decision.status != UpdateStatus.none;
            final color = outdated ? CupertinoTheme.of(context).primaryColor : null;
            return SettingsRow(
              onTap: widget.onTap,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.tr(outdated ? 'support.update' : 'support.version'),
                      maxLines: 3,
                      style: TextStyle(color: color),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    outdated ? '$current → ${decision.latestVersion}' : current,
                    style: TextStyle(color: color ?? secondaryColor(context)),
                  ),
                  const SizedBox(width: 6),
                  Icon(CupertinoIcons.chevron_right,
                      size: 16, color: secondaryColor(context)),
                ],
              ),
            );
          },
        ),
      );
}
