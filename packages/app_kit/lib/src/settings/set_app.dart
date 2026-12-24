import 'package:flutter/widgets.dart';

import 'settings_controller.dart';
import 'wire_enum.dart';

enum AppThemeMode with WireByName {
  system,
  light,
  dark;

  /// null means "follow the device".
  Brightness? get brightness => switch (this) {
        system => null,
        light => Brightness.light,
        dark => Brightness.dark,
      };
}

enum AppLanguage with WireByName {
  system,
  en,
  vi;

  Locale? get locale => this == system ? null : Locale(name);
}

enum OrientationMode with WireByName { portrait, landscape, auto }

/// App-wide look and behaviour, shared by every app built on this kit.
@immutable
class SetApp {
  const SetApp({
    this.isDarkMode = AppThemeMode.system,
    this.isLanguage = AppLanguage.system,
    this.orientation = OrientationMode.auto,
  });

  factory SetApp.fromJson(Map<String, Object?> json) => SetApp(
        isDarkMode: enumFromWire(AppThemeMode.values, json['isDarkMode'], AppThemeMode.system),
        isLanguage: enumFromWire(AppLanguage.values, json['isLanguage'], AppLanguage.system),
        orientation: enumFromWire(OrientationMode.values, json['orientation'], OrientationMode.auto),
      );

  final AppThemeMode isDarkMode;
  final AppLanguage isLanguage;
  final OrientationMode orientation;

  Map<String, Object?> toJson() => {
        'isDarkMode': isDarkMode.wire,
        'isLanguage': isLanguage.wire,
        'orientation': orientation.wire,
      };

  SetApp copyWith({
    AppThemeMode? isDarkMode,
    AppLanguage? isLanguage,
    OrientationMode? orientation,
  }) =>
      SetApp(
        isDarkMode: isDarkMode ?? this.isDarkMode,
        isLanguage: isLanguage ?? this.isLanguage,
        orientation: orientation ?? this.orientation,
      );

  static SettingsController<SetApp> controller() => SettingsController<SetApp>(
        storageKey: 'set_app',
        defaults: const SetApp(),
        fromJson: SetApp.fromJson,
        toJson: (value) => value.toJson(),
      );
}
