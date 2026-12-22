/// Places overlapping items of one day side by side.
library;

import 'models.dart';

class DaySpan<T> {
  const DaySpan(this.item, this.start, this.end);
  final T item;

  /// Minutes after midnight, already clipped to the day.
  final int start;
  final int end;
}

class PlacedSpan<T> {
  const PlacedSpan(this.item, this.start, this.end, this.lane, this.lanes);
  final T item;
  final int start;
  final int end;
  final int lane;

  /// Columns shared by the whole group of overlapping items.
  final int lanes;
}

/// The part of [from]..[to] that falls on [day], or null when it misses it.
DaySpan<T>? clipToDay<T>(T item, DateTime from, DateTime to, DateTime day) {
  final next = addDays(dateOnly(day), 1);
  if (!from.isBefore(next)) return null;
  // Wall-clock minutes, so days with a clock change still line up.
  final start = from.isBefore(day) ? 0 : from.hour * 60 + from.minute;
  final end = !to.isBefore(next) ? 1440 : to.hour * 60 + to.minute;
  if (to.isBefore(day) || to == day && from != to) return null;
  return DaySpan(item, start, end);
}

List<PlacedSpan<T>> layoutDay<T>(
  Iterable<DaySpan<T>> spans, {
  int minimum = 20,
}) {
  final sorted =
      [
        for (final s in spans)
          DaySpan(
            s.item,
            s.start.clamp(0, 1440 - minimum),
            // Short items still need room for a line of text.
            (s.end - s.start < minimum ? s.start + minimum : s.end).clamp(
              minimum,
              1440,
            ),
          ),
      ]..sort(
        (a, b) => a.start != b.start
            ? a.start.compareTo(b.start)
            : b.end.compareTo(a.end),
      );
  final out = <PlacedSpan<T>>[];
  var group = <(DaySpan<T>, int)>[];
  var laneEnds = <int>[];
  void flush() {
    for (final (s, lane) in group) {
      out.add(PlacedSpan(s.item, s.start, s.end, lane, laneEnds.length));
    }
    group = [];
    laneEnds = [];
  }

  for (final s in sorted) {
    if (laneEnds.isNotEmpty && laneEnds.every((end) => end <= s.start)) {
      flush();
    }
    var lane = laneEnds.indexWhere((end) => end <= s.start);
    if (lane < 0) {
      lane = laneEnds.length;
      laneEnds.add(s.end);
    } else {
      laneEnds[lane] = s.end;
    }
    group.add((s, lane));
  }
  flush();
  return out;
}

/// [minutes] rounded to the grid and kept inside the day.
int snapMinutes(double minutes, {int step = 15, int length = 0}) {
  final latest = 1440 - (length <= 0 ? step : length).clamp(step, 1440);
  final snapped = (minutes / step).round() * step;
  return snapped.clamp(0, latest - latest % step);
}

/// First day of the month grid that contains [month].
DateTime monthGridStart(DateTime month, int weekStart) {
  final first = DateTime(month.year, month.month);
  return addDays(first, -((first.weekday - weekStart + 7) % 7));
}

/// Rows the month needs, 4 to 6.
int monthGridRows(DateTime month, int weekStart) {
  final lead = (DateTime(month.year, month.month).weekday - weekStart + 7) % 7;
  final days = DateTime(month.year, month.month + 1, 0).day;
  return ((lead + days) / 7).ceil();
}

DateTime weekStartOf(DateTime day, int weekStart) =>
    addDays(dateOnly(day), -((day.weekday - weekStart + 7) % 7));
