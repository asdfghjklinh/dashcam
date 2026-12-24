import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../settings/set_app.dart';
import '../settings/settings_controller.dart';
import 'view_orientation.dart';

/// The Flutter UI stays locked to portrait so the bars never move. This
/// controller tells widgets how to rotate their content. It decides nothing
/// about the sensor: [native] delivers the already resolved orientation, so
/// the UI and the video overlay cannot disagree.
class OrientationController extends ValueNotifier<ViewOrientation> {
  OrientationController(this._settings, {required Stream<ViewOrientation> native})
      : super(ViewOrientation.portraitUp) {
    _settings.addListener(_apply);
    _subscription = native.listen((orientation) {
      _fromNative = orientation;
      _apply();
    });
    _apply();
  }

  static Future<void> lockInterfaceToPortrait() =>
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  final SettingsController<SetApp> _settings;
  late final StreamSubscription<ViewOrientation> _subscription;

  ViewOrientation _fromNative = ViewOrientation.portraitUp;

  /// Portrait needs no native input (native sends none in that mode).
  void _apply() => value = _settings.value.orientation == OrientationMode.portrait
      ? ViewOrientation.portraitUp
      : _fromNative;

  @override
  void dispose() {
    _settings.removeListener(_apply);
    _subscription.cancel();
    super.dispose();
  }
}
