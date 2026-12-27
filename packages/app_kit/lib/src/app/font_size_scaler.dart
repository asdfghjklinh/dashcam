import 'package:flutter/widgets.dart';

/// Adds [delta] points to every text size, on top of the device's own
/// text size setting.
@immutable
class OffsetTextScaler extends TextScaler {
  const OffsetTextScaler(this.system, this.delta);

  final TextScaler system;
  final double delta;

  /// The iOS body size.
  static const _body = 17.0;

  @override
  double scale(double fontSize) {
    // Some widgets ask for scale(1) to get a factor: keep that proportional.
    if (fontSize < 8) return system.scale(fontSize) * (_body + delta) / _body;
    return system.scale(fontSize) + delta;
  }

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => scale(_body) / _body;

  @override
  bool operator ==(Object other) =>
      other is OffsetTextScaler && other.system == system && other.delta == delta;

  @override
  int get hashCode => Object.hash(system, delta);
}
