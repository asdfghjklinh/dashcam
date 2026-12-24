/// How the user is holding the device. Upside down is not supported.
///
/// [landscapeLeft]: the top of the phone points LEFT (charging port on the right).
/// [landscapeRight]: the top of the phone points RIGHT.
enum ViewOrientation {
  portraitUp(quarterTurns: 0, turns: 0),
  landscapeLeft(quarterTurns: 1, turns: 0.25),
  landscapeRight(quarterTurns: 3, turns: -0.25);

  const ViewOrientation({required this.quarterTurns, required this.turns});

  /// Clockwise rotation for RotatedBox so content reads upright.
  final int quarterTurns;

  /// Signed value for AnimatedRotation, so it always takes the short way.
  final double turns;
}
