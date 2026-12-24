/// An enum with a stable string form, used for storage and native channels.
abstract interface class WireEnum implements Enum {
  String get wire;
}

/// For enums whose wire value equals the Dart name.
mixin WireByName on Enum implements WireEnum {
  @override
  String get wire => name;
}

T enumFromWire<T extends WireEnum>(List<T> values, Object? raw, T fallback) {
  for (final value in values) {
    if (value.wire == raw) return value;
  }
  return fallback;
}

/// Reads a bool from decoded JSON, tolerating missing or wrong types.
bool boolFromJson(Object? raw, bool fallback) => raw is bool ? raw : fallback;
