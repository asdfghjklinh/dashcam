import 'package:shared_preferences/shared_preferences.dart';

/// What native saved after measuring (UserDefaults on iOS).
typedef SavedCompute = ({String os, String choice});

const _osKey = 'dashcam.lane.compute.v1.os';
const _choiceKey = 'dashcam.lane.compute.v1.choice';

/// null unless both keys exist.
Future<SavedCompute?> readSavedCompute() async {
  final all = await SharedPreferencesAsync().getAll(allowList: {_osKey, _choiceKey});
  final os = all[_osKey];
  final choice = all[_choiceKey];
  if (os == null || choice == null) return null;
  return (os: '$os', choice: '$choice');
}
