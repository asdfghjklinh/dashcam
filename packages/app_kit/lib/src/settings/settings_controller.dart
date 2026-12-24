import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Holds one immutable settings object and persists it as a JSON blob.
class SettingsController<T> extends ChangeNotifier implements ValueListenable<T> {
  SettingsController({
    required this.storageKey,
    required T defaults,
    required T Function(Map<String, Object?> json) fromJson,
    required Map<String, Object?> Function(T value) toJson,
    SharedPreferencesAsync? preferences,
  })  : _value = defaults,
        _fromJson = fromJson,
        _toJson = toJson,
        _preferences = preferences ?? SharedPreferencesAsync();

  final String storageKey;
  final T Function(Map<String, Object?>) _fromJson;
  final Map<String, Object?> Function(T) _toJson;
  final SharedPreferencesAsync _preferences;
  T _value;

  @override
  T get value => _value;

  /// Call once before runApp. Corrupt or missing data keeps the defaults.
  Future<void> load() async {
    try {
      final raw = await _preferences.getString(storageKey);
      if (raw == null) return;
      _value = _fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
      notifyListeners();
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
    }
  }

  /// UI updates immediately; the write to disk follows.
  Future<void> update(T Function(T current) change) async {
    _value = change(_value);
    notifyListeners();
    await _preferences.setString(storageKey, jsonEncode(_toJson(_value)));
  }
}
