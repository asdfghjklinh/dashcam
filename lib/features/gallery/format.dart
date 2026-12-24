import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

/// 0:07, 3:25, 1:02:03
String formatDuration(Duration d) {
  String pad(int n) => n.toString().padLeft(2, '0');
  final minutes = d.inMinutes.remainder(60);
  final seconds = pad(d.inSeconds.remainder(60));
  return d.inHours > 0 ? '${d.inHours}:${pad(minutes)}:$seconds' : '$minutes:$seconds';
}

String formatTime(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// "Today", "Yesterday", or the full date in the app language.
String formatDay(BuildContext context, DateTime day, {DateTime? now}) {
  final today = now ?? DateTime.now();
  // Built from calendar fields, so clock changes cannot shift the day.
  bool isDay(int daysBack) {
    final d = DateTime(today.year, today.month, today.day - daysBack);
    return d.year == day.year && d.month == day.month && d.day == day.day;
  }

  if (isDay(0)) return context.tr('gallery.today');
  if (isDay(1)) return context.tr('gallery.yesterday');
  return context
      .tr('gallery.date')
      .replaceAll('{d}', '${day.day}')
      .replaceAll('{m}', '${day.month}')
      .replaceAll('{month}', CupertinoLocalizations.of(context).datePickerMonth(day.month))
      .replaceAll('{y}', '${day.year}');
}
