import 'package:flutter/widgets.dart';

import '../../core/models.dart';
import 'app_scope.dart';
import 'paper.dart';

export '../../core/device.dart' show deviceName;

const weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String weekdayShort(DateTime d) => weekdayNames[d.weekday - 1].substring(0, 3);
String monthShort(DateTime d) => monthNames[d.month - 1].substring(0, 3);

String shortDate(DateTime d, {int? thisYear}) =>
    '${d.day} ${monthShort(d)}${thisYear != null && thisYear != d.year ? ' ${d.year}' : ''}';

/// "Wednesday, 23 December".
String fullDay(DateTime d) =>
    '${weekdayNames[d.weekday - 1]}, ${d.day} ${monthNames[d.month - 1]}';

/// "Today", "Tomorrow", "Friday" within a week, then "12 Mar".
String friendlyDay(DateTime d, DateTime today) =>
    switch (daysBetween(today, d)) {
      0 => 'Today',
      1 => 'Tomorrow',
      -1 => 'Yesterday',
      > 1 && < 7 => weekdayNames[d.weekday - 1],
      _ => shortDate(d, thisYear: today.year),
    };

String clockTime(DateTime d, {required bool h24}) {
  final minute = d.minute.toString().padLeft(2, '0');
  if (h24) return '${d.hour.toString().padLeft(2, '0')}:$minute';
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final suffix = d.hour < 12 ? 'am' : 'pm';
  return d.minute == 0 ? '$hour $suffix' : '$hour:$minute $suffix';
}

String duration(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return h == 0
      ? '$m min'
      : m == 0
      ? '$h hr'
      : '$h hr $m min';
}

/// What is left of a focus round. On e-ink in minutes, so the screen has to
/// refresh only once in each of them.
String countdown(int seconds) {
  if (Paper.isOn) return duration((seconds / 60).ceil());
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

String plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : many ?? '${one}s'}';

extension FormatContext on BuildContext {
  bool get h24 {
    final choice = store.setting<bool>('h24');
    if (choice != null) return choice;
    final todoist = store.user['time_format'];
    return todoist == null
        ? MediaQuery.alwaysUse24HourFormatOf(this)
        : todoist == 0;
  }

  String time(DateTime d) => clockTime(d, h24: h24);

  /// "Tomorrow 9:00", with the end when the task has a length.
  String dueText(Task t) {
    final due = t.due;
    if (due == null) return '';
    final day = friendlyDay(due.day, store.today);
    return due.hasTime ? '$day ${timeText(t)}' : day;
  }

  /// "9:00 to 9:45" for a timed task.
  String timeText(Task t) =>
      '${time(t.due!.date)}${t.durationMinutes == null ? '' : ' to ${time(t.end!)}'}';
}

/// Todoist titles may hold Markdown; lists show the words only.
String plain(String text) => text
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)\s]+\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'\*\*|__|~~|`'), '');

final _links = RegExp(r'https?://[^\s)\]]+');
List<String> linksIn(String text) =>
    {for (final m in _links.allMatches(text)) m[0]!}.toList();
