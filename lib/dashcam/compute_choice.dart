import 'package:shared_preferences/shared_preferences.dart';

/// Native saves these after measuring (UserDefaults on iOS).
const _keys = ['dashcam.lane.compute.v1.choice', 'dashcam.lane.compute.v1.os'];

Future<bool> hasSavedComputeChoice() async {
  final preferences = SharedPreferencesAsync();
  for (final key in _keys) {
    if (!await preferences.containsKey(key)) return false;
  }
  return true;
}
