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

enum AppFontSize with WireByName {
  small(-2),
  medium(0),
  large(2);

  const AppFontSize(this.delta);

  /// Points added to every text size.
  final double delta;
}

/// App-wide look and behaviour, shared by every app built on this kit.
@immutable
class SetApp {
  const SetApp({
    this.isDarkMode = AppThemeMode.system,
    this.isLanguage = AppLanguage.system,
    this.orientation = OrientationMode.auto,
    this.isFontSize = AppFontSize.medium,
  });

  factory SetApp.fromJson(Map<String, Object?> json) => SetApp(
        isDarkMode: enumFromWire(AppThemeMode.values, json['isDarkMode'], AppThemeMode.system),
        isLanguage: enumFromWire(AppLanguage.values, json['isLanguage'], AppLanguage.system),
        orientation: enumFromWire(OrientationMode.values, json['orientation'], OrientationMode.auto),
        isFontSize: enumFromWire(AppFontSize.values, json['isFontSize'], AppFontSize.medium),
      );

  final AppThemeMode isDarkMode;
  final AppLanguage isLanguage;
  final OrientationMode orientation;
  final AppFontSize isFontSize;

  Map<String, Object?> toJson() => {
        'isDarkMode': isDarkMode.wire,
        'isLanguage': isLanguage.wire,
        'orientation': orientation.wire,
        'isFontSize': isFontSize.wire,
      };

  SetApp copyWith({
    AppThemeMode? isDarkMode,
    AppLanguage? isLanguage,
    OrientationMode? orientation,
    AppFontSize? isFontSize,
  }) =>
      SetApp(
        isDarkMode: isDarkMode ?? this.isDarkMode,
        isLanguage: isLanguage ?? this.isLanguage,
        orientation: orientation ?? this.orientation,
        isFontSize: isFontSize ?? this.isFontSize,
      );

  static SettingsController<SetApp> controller() => SettingsController<SetApp>(
        storageKey: 'set_app',
        defaults: const SetApp(),
        fromJson: SetApp.fromJson,
        toJson: (value) => value.toJson(),
      );
}
