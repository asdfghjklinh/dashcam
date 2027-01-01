/// "2.10.0" -> [2, 10, 0]. A leading "v", "-beta" and "+42" are ignored.
/// null when it is not a version.
List<int>? parseVersion(String text) {
  var core = text.trim();
  if (core.startsWith('v') || core.startsWith('V')) core = core.substring(1);
  core = core.split(RegExp(r'[-+]')).first;
  final parts = <int>[];
  for (final part in core.split('.')) {
    final number = int.tryParse(part);
    if (number == null || number < 0) return null;
    parts.add(number);
  }
  return parts;
}

/// Negative, zero or positive as [a] is older than, equal to or newer than [b].
/// Missing parts count as 0, so "1.2" equals "1.2.0".
/// null when either one is not a version.
int? compareVersions(String a, String b) {
  final left = parseVersion(a);
  final right = parseVersion(b);
  if (left == null || right == null) return null;
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final x = i < left.length ? left[i] : 0;
    final y = i < right.length ? right[i] : 0;
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}
