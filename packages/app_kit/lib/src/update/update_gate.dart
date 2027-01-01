import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';

import '../analytics/analytics.dart';
import '../orientation/view_orientation.dart';
import 'app_update.dart';
import 'update_checker.dart';
import 'update_screen.dart';

/// Put it around the first page. Checks at launch and on every return to the
/// app, and shows [UpdateScreen] when needed.
class AppUpdateGate extends StatefulWidget {
  const AppUpdateGate({
    super.key,
    required this.checker,
    required this.orientation,
    required this.openStore,
    required this.child,
    this.busy,
    this.isBusy,
    this.onBlockingChanged,
  });

  final UpdateChecker checker;
  final ValueNotifier<ViewOrientation> orientation;
  final Future<void> Function() openStore;
  final Widget child;

  /// While [isBusy] is true nothing is shown, so work that must not be
  /// interrupted (a recording) is left alone. [busy] tells when to look again.
  final Listenable? busy;
  final bool Function()? isBusy;

  /// true while a forced update covers the app.
  final ValueChanged<bool>? onBlockingChanged;

  @override
  State<AppUpdateGate> createState() => _AppUpdateGateState();
}

class _AppUpdateGateState extends State<AppUpdateGate> {
  late final AppLifecycleListener _lifecycle;
  UpdateDecision _decision = UpdateDecision.none;
  Route<UpdateAction>? _route;
  UpdateDecision? _shown;

  /// An optional version already answered since launch.
  String? _answered;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _check);
    widget.busy?.addListener(_present);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    widget.busy?.removeListener(_present);
    _lifecycle.dispose();
    super.dispose();
  }

  /// Saved values first (works offline), then fresh ones.
  Future<void> _check() async {
    try {
      await _evaluate();
      await widget.checker.config.refresh();
      await _evaluate();
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
    }
  }

  Future<void> _evaluate() async {
    final next = await widget.checker.check();
    if (!mounted) return;
    _decision = next;
    _present();
  }

  /// Makes what is on screen match [_decision].
  void _present() {
    if (!mounted || (widget.isBusy?.call() ?? false)) return;
    var wanted = _decision;
    if (wanted.status == UpdateStatus.optional && wanted.latestVersion == _answered) {
      wanted = UpdateDecision.none;
    }
    if (_route != null && wanted == _shown) return;

    final navigator = Navigator.of(context, rootNavigator: true);
    final old = _route;
    if (old != null) {
      _route = null;
      navigator.removeRoute(old);
      if (_shown?.status == UpdateStatus.force) widget.onBlockingChanged?.call(false);
    }
    if (wanted.status == UpdateStatus.none) return;
    unawaited(_show(navigator, wanted));
  }

  Future<void> _show(NavigatorState navigator, UpdateDecision decision) async {
    final forced = decision.status == UpdateStatus.force;
    final route = PageRouteBuilder<UpdateAction>(
      opaque: forced,
      transitionDuration: const Duration(milliseconds: 250),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (_, _, _) => UpdateScreen(
        decision: decision,
        orientation: widget.orientation,
        onUpdate: () {
          _log(decision, 'update');
          unawaited(widget.openStore());
        },
      ),
    );
    _route = route;
    _shown = decision;
    if (forced) widget.onBlockingChanged?.call(true);
    _log(decision, 'shown');

    final action = await navigator.push(route);
    if (!identical(_route, route)) return; // replaced by us, not by the user
    _route = null;
    if (forced) return;
    _answered = decision.latestVersion;
    // The system back button gives no action: the same as "Later".
    if (action != UpdateAction.update) {
      _log(decision, 'later');
      await widget.checker.postpone(decision);
    }
  }

  void _log(UpdateDecision decision, String action) =>
      Analytics.instance.logEvent('update_prompt', {
        'status': decision.status.name,
        'latest': decision.latestVersion,
        'action': action,
      });

  @override
  Widget build(BuildContext context) => widget.child;
}
