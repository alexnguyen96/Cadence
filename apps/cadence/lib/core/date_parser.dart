import 'models.dart';
import 'recurrence.dart';

/// A date phrase found in free text.
class DateMatch {
  const DateMatch({
    required this.start,
    required this.end,
    required this.text,
    this.date,
    this.hasDate = true,
    this.hasTime = false,
    this.recurrence,
    this.durationMinutes,
  });

  final int start;
  final int end;
  final String text;

  /// Local wall-clock value of the first occurrence.
  final DateTime? date;

  /// False for a time on its own ("at 5pm"), which defaults to the next one.
  final bool hasDate;
  final bool hasTime;
  final Recurrence? recurrence;
  final int? durationMinutes;

  /// The wording to send to Todoist. Its due-date parser rejects "for 45min",
  /// which only quick-add understands.
  String get dueString => text
      .replaceFirst(
        RegExp(
          r'\s+for\s+(?:(?:\d+|an?|one|two|three)\s*(?:minutes?|mins?|hours?|hrs?|m|h)\b\s*)+',
          caseSensitive: false,
        ),
        ' ',
      )
      .trim();

  Due toDue() => Due(
    date: date!,
    hasTime: hasTime,
    string: dueString,
    isRecurring: recurrence != null,
  );
}

class _Token {
  const _Token(this.text, this.start, this.end);
  final String text;
  final int start;
  final int end;
  int? get number => int.tryParse(text);
}

typedef _Hit<T> = ({T value, int next});
typedef _Clock = ({int minutes, bool explicit});
typedef _Span = ({int start, int? length});

/// Todoist's English date language.
///
/// Phrases are recognised on the device for highlighting and offline use. The
/// original wording is also sent to Todoist, whose own parser has the last
/// word.
class DateParser {
  DateParser({
    required this.now,
    this.dayFirst = false,
    this.nextWeekDay = DateTime.monday,
    this.weekendDay = DateTime.saturday,
  });

  final DateTime now;
  final bool dayFirst;
  final int nextWeekDay;
  final int weekendDay;

  late List<_Token> _t;
  late String _src;

  DateTime get _today => dateOnly(now);

  static const _weekdays = {
    'monday': 1,
    'mon': 1,
    'mondays': 1,
    'tuesday': 2,
    'tue': 2,
    'tues': 2,
    'tuesdays': 2,
    'wednesday': 3,
    'wed': 3,
    'weds': 3,
    'wednesdays': 3,
    'thursday': 4,
    'thu': 4,
    'thur': 4,
    'thurs': 4,
    'thursdays': 4,
    'friday': 5,
    'fri': 5,
    'fridays': 5,
    'saturday': 6,
    'sat': 6,
    'saturdays': 6,
    'sunday': 7,
    'sun': 7,
    'sundays': 7,
  };

  static const _months = {
    'january': 1,
    'jan': 1,
    'february': 2,
    'feb': 2,
    'march': 3,
    'mar': 3,
    'april': 4,
    'apr': 4,
    'may': 5,
    'june': 6,
    'jun': 6,
    'july': 7,
    'jul': 7,
    'august': 8,
    'aug': 8,
    'september': 9,
    'sep': 9,
    'sept': 9,
    'october': 10,
    'oct': 10,
    'november': 11,
    'nov': 11,
    'december': 12,
    'dec': 12,
  };

  static const _numberWords = {
    'a': 1,
    'an': 1,
    'one': 1,
    'two': 2,
    'three': 3,
    'four': 4,
    'five': 5,
    'six': 6,
    'seven': 7,
    'eight': 8,
    'nine': 9,
    'ten': 10,
  };

  static const _ordinalWords = {
    'first': 1,
    'second': 2,
    'third': 3,
    'fourth': 4,
    'fifth': 5,
    'last': -1,
  };

  static const _units = {
    'minute': 'minute',
    'minutes': 'minute',
    'min': 'minute',
    'mins': 'minute',
    'hour': 'hour',
    'hours': 'hour',
    'hr': 'hour',
    'hrs': 'hour',
    'day': 'day',
    'days': 'day',
    'week': 'week',
    'weeks': 'week',
    'month': 'month',
    'months': 'month',
    'year': 'year',
    'years': 'year',
    'quarter': 'quarter',
    'quarters': 'quarter',
  };

  /// The phrase Todoist would act on: the last one, with a separate date and
  /// time combined ("call at 5pm tomorrow").
  DateMatch? parse(String text) {
    final all = matches(text);
    return all.isEmpty ? null : all.last;
  }

  /// Parses [text] only when the whole string is a date phrase.
  DateMatch? parseExact(String text) {
    final trimmed = text.trim();
    final hit = parse(trimmed);
    return hit != null && hit.start == 0 && hit.end == trimmed.length
        ? hit
        : null;
  }

  List<DateMatch> matches(String text) {
    _src = text;
    _t = [
      for (final m in RegExp(r"[A-Za-z]+|\d+|[^\sA-Za-z\d]").allMatches(text))
        _Token(m[0]!.toLowerCase(), m.start, m.end),
    ];
    final found = <DateMatch>[];
    var i = 0;
    while (i < _t.length) {
      final hit = _phrase(i);
      if (hit != null && _bounded(i, hit.next)) {
        found.add(hit.value);
        i = hit.next;
      } else {
        i++;
      }
    }
    return found;
  }

  bool _bounded(int from, int next) {
    final start = _t[from].start;
    final end = _t[next - 1].end;
    final word = RegExp(r'[A-Za-z0-9]');
    if (start > 0 && word.hasMatch(_src[start - 1])) return false;
    // "#mon" and "@today" are a project and a label, not dates.
    if (start > 0 && '#@/\\'.contains(_src[start - 1])) return false;
    return end >= _src.length || !word.hasMatch(_src[end]);
  }

  String? _at(int i) => i >= 0 && i < _t.length ? _t[i].text : null;
  int? _num(int i) => i >= 0 && i < _t.length ? _t[i].number : null;
  bool _glued(int i) => i > 0 && i < _t.length && _t[i].start == _t[i - 1].end;

  DateMatch _build(
    int from,
    int next, {
    required DateTime date,
    bool hasDate = true,
    bool hasTime = false,
    Recurrence? recurrence,
    int? duration,
  }) => DateMatch(
    start: _t[from].start,
    end: _t[next - 1].end,
    text: _src.substring(_t[from].start, _t[next - 1].end),
    date: date,
    hasDate: hasDate,
    hasTime: hasTime,
    recurrence: recurrence,
    durationMinutes: duration,
  );

  // ---------------------------------------------------------------- phrases

  _Hit<DateMatch>? _phrase(int i) => _recurring(i) ?? _single(i);

  _Hit<DateMatch>? _single(int i) {
    // "in 3 hours" carries its own time.
    final relative = _relativeClock(i);
    if (relative != null) {
      return (
        value: _build(i, relative.next, date: relative.value, hasTime: true),
        next: relative.next,
      );
    }

    final dateStart = _at(i) == 'on' || _at(i) == 'by' ? i + 1 : i;
    final date = _date(dateStart);
    if (date != null) {
      final time = _time(date.next);
      var next = time?.next ?? date.next;
      final spoken = _at(dateStart) == 'tonight' ? 22 * 60 : null;
      final clock = time?.value.start ?? spoken;
      var length = time?.value.length;
      if (clock != null) {
        final duration = _duration(next);
        if (duration != null) {
          length = duration.value;
          next = duration.next;
        }
      }
      var value = _withClock(date.value, clock);
      if (spoken != null && !value.isAfter(now)) value = addDays(value, 1);
      return (
        value: _build(
          i,
          next,
          date: value,
          hasTime: clock != null,
          duration: length,
        ),
        next: next,
      );
    }

    final time = _time(i, standalone: true);
    if (time == null) return null;
    var next = time.next;
    var length = time.value.length;
    var duration = _duration(next);
    if (duration != null) {
      length = duration.value;
      next = duration.next;
    }
    // "5pm tomorrow"
    final afterTime = _date(_at(next) == 'on' ? next + 1 : next);
    if (afterTime != null) {
      next = afterTime.next;
      duration = _duration(next);
      if (duration != null) {
        length = duration.value;
        next = duration.next;
      }
      return (
        value: _build(
          i,
          next,
          date: _withClock(afterTime.value, time.value.start),
          hasTime: true,
          duration: length,
        ),
        next: next,
      );
    }
    var date0 = _withClock(_today, time.value.start);
    if (!date0.isAfter(now)) date0 = addDays(date0, 1);
    return (
      value: _build(
        i,
        next,
        date: date0,
        hasDate: false,
        hasTime: true,
        duration: length,
      ),
      next: next,
    );
  }

  DateTime _withClock(DateTime day, int? minutes) => minutes == null
      ? dateOnly(day)
      : DateTime(day.year, day.month, day.day, minutes ~/ 60, minutes % 60);

  // -------------------------------------------------------------- recurring

  _Hit<DateMatch>? _recurring(int i) {
    var j = i;
    var fromCompletion = false;
    Recurrence? rule;
    int? clock;
    final skipsFirst = _otherWeekday(i);

    switch (_at(j)) {
      case 'daily':
        rule = const Recurrence(kind: RepeatKind.days);
      case 'weekly':
        rule = const Recurrence(kind: RepeatKind.weeks);
      case 'monthly':
        rule = const Recurrence(kind: RepeatKind.months);
      case 'quarterly':
        rule = const Recurrence(kind: RepeatKind.months, interval: 3);
      case 'yearly' || 'annually':
        rule = const Recurrence(kind: RepeatKind.years);
      case 'every' || 'ev' || 'each':
        j++;
        if (_at(j) == '!' && _glued(j)) {
          fromCompletion = true;
          j++;
        }
        final spec = _spec(j);
        if (spec == null) return null;
        rule = spec.value.rule;
        clock = spec.value.clock;
        j = spec.next - 1;
      default:
        // "after 3 days" is Todoist shorthand for "every! 3 days".
        if (_at(j) == 'after') {
          final n = _count(j + 1);
          final unit = n == null ? null : _units[_at(n.next)];
          if (n == null || unit == null) return null;
          rule = _intervalRule(unit, n.value);
          fromCompletion = true;
          j = n.next;
        } else {
          return null;
        }
    }
    j++;

    var softClock = clock != null;
    int? length;
    DateTime? start;
    DateTime? end;
    int? times;
    String? timesUnit;
    var progress = true;
    while (progress) {
      progress = false;
      final word = _at(j);
      if (word == 'starting' || word == 'from' || word == 'beginning') {
        final s = _date(_at(j + 1) == 'on' ? j + 2 : j + 1);
        if (s != null) {
          start = s.value;
          j = s.next;
          progress = true;
          continue;
        }
        final startClock = _time(j + 1, standalone: true);
        if (startClock != null && word != 'from') {
          clock = startClock.value.start;
          j = startClock.next;
          progress = true;
          continue;
        }
      }
      if (word == 'ending' || word == 'until' || word == 'til') {
        final e = _date(_at(j + 1) == 'on' ? j + 2 : j + 1);
        if (e != null) {
          end = e.value;
          j = e.next;
          progress = true;
          continue;
        }
      }
      if (word == 'for') {
        final d = _duration(j);
        if (d != null && clock != null) {
          length = d.value;
          j = d.next;
          progress = true;
          continue;
        }
        final n = _count(j + 1);
        final unit = n == null ? null : _units[_at(n.next)];
        if (n != null && unit != null && unit != 'minute' && unit != 'hour') {
          times = n.value;
          timesUnit = unit;
          j = n.next + 1;
          progress = true;
          continue;
        }
      }
      if (clock == null || softClock) {
        final time = _time(j);
        if (time != null) {
          softClock = false;
          clock = time.value.start;
          length = time.value.length ?? length;
          j = time.next;
          progress = true;
        }
      }
    }

    final timed =
        clock != null ||
        rule.kind == RepeatKind.hours ||
        rule.kind == RepeatKind.minutes;
    final from = start ?? _today;
    rule = Recurrence(
      kind: rule.kind,
      interval: rule.interval,
      weekdays: rule.weekdays,
      monthDays: rule.monthDays,
      nth: rule.nth,
      yearDates: rule.yearDates,
      fromCompletion: fromCompletion,
      hasTime: timed,
      start: start,
    );

    DateTime date;
    if (rule.kind == RepeatKind.hours || rule.kind == RepeatKind.minutes) {
      if (clock != null || start != null) {
        date = _withClock(from, clock ?? 0);
        while (!date.isAfter(now)) {
          date = date.add(
            rule.kind == RepeatKind.hours
                ? Duration(hours: rule.interval)
                : Duration(minutes: rule.interval),
          );
        }
      } else {
        date = DateTime(now.year, now.month, now.day, now.hour, now.minute);
      }
    } else {
      date = _withClock(rule.first(from), clock);
      if (skipsFirst && start == null) date = addDays(date, 7);
      // Today's slot has already gone by.
      if (clock != null && start == null && !date.isAfter(now)) {
        final interval =
            rule.kind == RepeatKind.days ||
            rule.kind == RepeatKind.weeks ||
            rule.kind == RepeatKind.months ||
            rule.kind == RepeatKind.years;
        date = interval && rule.kind == RepeatKind.days
            ? addDays(date, 1)
            : rule.advance(date, now) ?? date;
      }
    }
    if (times != null) {
      end = addDays(switch (timesUnit) {
        'week' => addDays(dateOnly(date), 7 * times),
        'month' => DateTime(date.year, date.month + times, date.day),
        'year' => DateTime(date.year + times, date.month, date.day),
        _ => addDays(dateOnly(date), times),
      }, -1);
    }
    return (
      value: _build(
        i,
        j,
        date: date,
        hasTime: timed,
        recurrence: end == null ? rule : rule.copyWith(end: end),
        duration: length,
      ),
      next: j,
    );
  }

  bool _otherWeekday(int i) {
    final k = _at(i + 1) == '!' ? i + 2 : i + 1;
    return _at(k) == 'other' && _weekdays.containsKey(_at(k + 1));
  }

  static Recurrence _intervalRule(String unit, int n) => switch (unit) {
    'minute' => Recurrence(kind: RepeatKind.minutes, interval: n),
    'hour' => Recurrence(kind: RepeatKind.hours, interval: n),
    'day' => Recurrence(kind: RepeatKind.days, interval: n),
    'week' => Recurrence(kind: RepeatKind.weeks, interval: n),
    'month' => Recurrence(kind: RepeatKind.months, interval: n),
    'quarter' => Recurrence(kind: RepeatKind.months, interval: 3 * n),
    _ => Recurrence(kind: RepeatKind.years, interval: n),
  };

  /// What follows "every".
  _Hit<({Recurrence rule, int? clock})>? _spec(int i) {
    ({Recurrence rule, int? clock}) plain(Recurrence rule) =>
        (rule: rule, clock: null);

    switch (_at(i)) {
      case 'morning':
        return (
          value: (rule: const Recurrence(kind: RepeatKind.days), clock: 9 * 60),
          next: i + 1,
        );
      case 'afternoon':
        return (
          value: (
            rule: const Recurrence(kind: RepeatKind.days),
            clock: 12 * 60,
          ),
          next: i + 1,
        );
      case 'evening':
        return (
          value: (
            rule: const Recurrence(kind: RepeatKind.days),
            clock: 19 * 60,
          ),
          next: i + 1,
        );
      case 'night':
        return (
          value: (
            rule: const Recurrence(kind: RepeatKind.days),
            clock: 22 * 60,
          ),
          next: i + 1,
        );
      case 'weekday' || 'weekdays' || 'workday' || 'workdays':
        return (
          value: plain(
            const Recurrence(
              kind: RepeatKind.weekdays,
              weekdays: {1, 2, 3, 4, 5},
            ),
          ),
          next: i + 1,
        );
      case 'weekend' || 'weekends':
        return (
          value: plain(
            Recurrence(kind: RepeatKind.weekdays, weekdays: {weekendDay}),
          ),
          next: i + 1,
        );
    }

    // "every other week", "every other friday"
    var j = i;
    var interval = 1;
    if (_at(j) == 'other') {
      interval = 2;
      j++;
    }
    final unit = _units[_at(j)];
    if (unit != null) {
      return (value: plain(_intervalRule(unit, interval)), next: j + 1);
    }

    final holiday = _holiday(j);
    if (holiday != null) {
      return (
        value: plain(
          Recurrence(kind: RepeatKind.yearDates, yearDates: [holiday.value]),
        ),
        next: holiday.next,
      );
    }

    // "every mon, wed and fri"
    if (_weekdays.containsKey(_at(j))) {
      final days = <int>{};
      final list = _list<int>(j, (k) {
        final day = _weekdays[_at(k)];
        return day == null ? null : (value: day, next: k + 1);
      })!;
      days.addAll(list.value);
      return (
        value: plain(
          Recurrence(
            kind: RepeatKind.weekdays,
            weekdays: days,
            interval: interval,
          ),
        ),
        next: list.next,
      );
    }

    // "every 3 days", "every 2 weeks"
    final count = _count(j);
    if (count != null) {
      final u = _units[_at(count.next)];
      if (u == 'week' && _at(count.next + 1) == 'on') {
        final days = _list<int>(count.next + 2, (k) {
          final day = _weekdays[_at(k)];
          return day == null ? null : (value: day, next: k + 1);
        });
        if (days != null) {
          return (
            value: plain(
              Recurrence(
                kind: RepeatKind.weekdays,
                weekdays: days.value.toSet(),
                interval: count.value,
              ),
            ),
            next: days.next,
          );
        }
      }
      if (u != null) {
        return (
          value: plain(_intervalRule(u, count.value)),
          next: count.next + 1,
        );
      }
    }

    // "every 3rd friday", "every last day", "every 2nd week"
    final ordinals = _list<Object>(j, (k) {
      final ordinal = _ordinal(k);
      if (ordinal == null) return null;
      final word = _at(ordinal.next);
      final weekday = _weekdays[word];
      if (weekday != null) {
        final month = _months[_at(ordinal.next + 1)];
        return (
          value: (nth: ordinal.value, weekday: weekday, month: month),
          next: ordinal.next + (month == null ? 1 : 2),
        );
      }
      return null;
    });
    if (ordinals != null) {
      return (
        value: plain(
          Recurrence(
            kind: RepeatKind.nthWeekday,
            nth: ordinals.value.cast<NthWeekday>(),
          ),
        ),
        next: ordinals.next,
      );
    }
    final ordinal = _ordinal(j);
    if (ordinal != null) {
      final word = _at(ordinal.next);
      if (word == 'workday' || word == 'weekday') {
        return (
          value: plain(
            Recurrence(
              kind: RepeatKind.workday,
              interval: ordinal.value < 0 ? -1 : 1,
            ),
          ),
          next: ordinal.next + 1,
        );
      }
      if (word == 'day' && ordinal.value < 0) {
        return (
          value: plain(
            const Recurrence(kind: RepeatKind.monthDays, monthDays: [-1]),
          ),
          next: ordinal.next + 1,
        );
      }
      final u = _units[word];
      if (u != null && ordinal.value > 0) {
        return (
          value: plain(_intervalRule(u, ordinal.value)),
          next: ordinal.next + 1,
        );
      }
    }

    // "every 14 jan, 15 jun" / "every jan 27"
    final dates = _list<MonthDay>(j, _monthDay);
    if (dates != null) {
      return (
        value: plain(
          Recurrence(kind: RepeatKind.yearDates, yearDates: dates.value),
        ),
        next: dates.next,
      );
    }

    // "every 15th", "every 2, 15, 27"
    final days = _list<int>(j, (k) {
      final n = _num(k);
      if (n == null || n < 1 || n > 31) return null;
      final suffixed = _isSuffix(k + 1);
      // A bare number followed by a clock marker is a time, not a day.
      if (!suffixed && _clockAt(k) != null) return null;
      return (value: n, next: k + (suffixed ? 2 : 1));
    });
    if (days != null) {
      return (
        value: plain(
          Recurrence(kind: RepeatKind.monthDays, monthDays: days.value),
        ),
        next: days.next,
      );
    }

    // "every 9am"
    final clock = _time(j, standalone: true);
    if (clock != null) {
      return (
        value: (
          rule: const Recurrence(kind: RepeatKind.days),
          clock: clock.value.start,
        ),
        next: clock.next,
      );
    }
    return null;
  }

  _Hit<List<T>>? _list<T>(int i, _Hit<T>? Function(int) item) {
    final first = item(i);
    if (first == null) return null;
    final values = [first.value];
    var next = first.next;
    while (true) {
      var k = next;
      if (_at(k) == ',') k++;
      if (_at(k) == 'and' || _at(k) == '&') k++;
      if (k == next) break;
      final more = item(k);
      if (more == null) break;
      values.add(more.value);
      next = more.next;
    }
    return (value: values, next: next);
  }

  // ------------------------------------------------------------------ dates

  _Hit<int>? _count(int i) {
    final n = _num(i) ?? _numberWords[_at(i)];
    return n == null || n < 1 || n > 9999 ? null : (value: n, next: i + 1);
  }

  bool _isSuffix(int i) =>
      _glued(i) && const {'st', 'nd', 'rd', 'th'}.contains(_at(i));

  _Hit<int>? _ordinal(int i) {
    final word = _ordinalWords[_at(i)];
    if (word != null) return (value: word, next: i + 1);
    final n = _num(i);
    return n != null && _isSuffix(i + 1) ? (value: n, next: i + 2) : null;
  }

  /// "jan 27", "27 jan", "27th of january"
  _Hit<MonthDay>? _monthDay(int i) {
    final month = _months[_at(i)];
    if (month != null) {
      final day = _num(i + 1);
      if (day == null || day < 1 || day > 31) return null;
      if (_clockAt(i + 1) != null) return null;
      return (
        value: (month: month, day: day),
        next: i + (_isSuffix(i + 2) ? 3 : 2),
      );
    }
    final day = _num(i);
    if (day == null || day < 1 || day > 31) return null;
    var k = i + (_isSuffix(i + 1) ? 2 : 1);
    if (_at(k) == 'of') k++;
    final after = _months[_at(k)];
    return after == null
        ? null
        : (value: (month: after, day: day), next: k + 1);
  }

  _Hit<MonthDay>? _holiday(int i) {
    bool words(List<String> w) {
      for (var k = 0; k < w.length; k++) {
        if (_at(i + k) != w[k]) return false;
      }
      return true;
    }

    // "new year's eve" tokenises as new / year / ' / s / eve.
    for (final (phrase, value) in const [
      (['new', 'year', "'", 's', 'eve'], (month: 12, day: 31)),
      (['new', 'year', "'", 's', 'day'], (month: 1, day: 1)),
      (['new', 'years', 'eve'], (month: 12, day: 31)),
      (['new', 'years', 'day'], (month: 1, day: 1)),
      (['new', 'year', 'eve'], (month: 12, day: 31)),
      (['new', 'year', 'day'], (month: 1, day: 1)),
      (['valentine', "'", 's', 'day'], (month: 2, day: 14)),
      (['valentine'], (month: 2, day: 14)),
      (['halloween'], (month: 10, day: 31)),
      (['christmas', 'eve'], (month: 12, day: 24)),
      (['christmas'], (month: 12, day: 25)),
    ]) {
      if (words(phrase)) return (value: value, next: i + phrase.length);
    }
    return null;
  }

  DateTime _nextWeekday(int weekday, {bool includeToday = false}) {
    final delta = (weekday - _today.weekday + 7) % 7;
    return addDays(_today, delta == 0 && !includeToday ? 7 : delta);
  }

  DateTime get _nextMonday => addDays(_today, 8 - _today.weekday);

  DateTime _shift(DateTime from, String unit, int n) => switch (unit) {
    'day' => addDays(from, n),
    'week' => addDays(from, 7 * n),
    'month' => _clampedMonth(from, n),
    'quarter' => _clampedMonth(from, 3 * n),
    _ => _clampedMonth(from, 12 * n),
  };

  DateTime _clampedMonth(DateTime d, int months) {
    final total = d.month - 1 + months;
    final year = d.year + (total / 12).floor();
    final month = total % 12 + 1;
    final last = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, d.day > last ? last : d.day);
  }

  DateTime _upcoming(int month, int day) {
    final candidate = DateTime(_today.year, month, day);
    return candidate.isBefore(_today)
        ? DateTime(_today.year + 1, month, day)
        : candidate;
  }

  _Hit<DateTime>? _date(int i) {
    final word = _at(i);
    if (word == null) return null;

    switch (word) {
      case 'today' || 'tod' || 'tonight':
        return (value: _today, next: i + 1);
      case 'tomorrow' || 'tom' || 'tmr' || 'tmrw':
        return (value: addDays(_today, 1), next: i + 1);
      case 'yesterday':
        return (value: addDays(_today, -1), next: i + 1);
      case 'weekend':
        return (
          value: _nextWeekday(weekendDay, includeToday: true),
          next: i + 1,
        );
      case 'this':
        final after = _at(i + 1);
        if (after == 'weekend') {
          return (
            value: _nextWeekday(weekendDay, includeToday: true),
            next: i + 2,
          );
        }
        final day = _weekdays[after];
        if (day != null) {
          return (value: _nextWeekday(day, includeToday: true), next: i + 2);
        }
        final part = _dayparts[after];
        if (part != null) return (value: _today, next: i + 1);
      case 'later':
        if (_at(i + 1) == 'this' && _at(i + 2) == 'week') {
          return (value: addDays(_today, 2), next: i + 3);
        }
      case 'next':
        final after = _at(i + 1);
        final day = _weekdays[after];
        if (day != null) {
          return (value: addDays(_nextMonday, day - 1), next: i + 2);
        }
        switch (after) {
          case 'week':
            return (value: _nextWeekday(nextWeekDay), next: i + 2);
          case 'weekend':
            return (value: addDays(_nextMonday, weekendDay - 1), next: i + 2);
          case 'month':
            return (value: _clampedMonth(_today, 1), next: i + 2);
          case 'year':
            return (value: _clampedMonth(_today, 12), next: i + 2);
        }
      case 'mid':
        final month = _months[_at(i + 1)];
        if (month != null) return (value: _upcoming(month, 15), next: i + 2);
      case 'end':
        if (_at(i + 1) == 'of') {
          if (_at(i + 2) == 'month') {
            return (
              value: DateTime(_today.year, _today.month + 1, 0),
              next: i + 3,
            );
          }
        }
      case 'in':
        final n = _count(i + 1);
        final unit = n == null ? null : _units[_at(n.next)];
        if (n != null && unit != null && unit != 'minute' && unit != 'hour') {
          return (value: _shift(_today, unit, n.value), next: n.next + 1);
        }
      case '+':
        final n = _num(i + 1);
        final unit = _units[_at(i + 2)];
        if (n != null && unit != null && unit != 'minute' && unit != 'hour') {
          return (value: _shift(_today, unit, n), next: i + 3);
        }
    }

    final weekday = _weekdays[word];
    if (weekday != null) {
      return (value: _nextWeekday(weekday, includeToday: true), next: i + 1);
    }

    // "5 days before christmas", "2 weeks from now"
    final n = _count(i);
    if (n != null && _num(i) != null) {
      final unit = _units[_at(n.next)];
      if (unit != null && unit != 'minute' && unit != 'hour') {
        final link = _at(n.next + 1);
        if (link == 'from' && _at(n.next + 2) == 'now') {
          return (value: _shift(_today, unit, n.value), next: n.next + 3);
        }
        if (link == 'before' || link == 'after' || link == 'from') {
          final anchor = _date(n.next + 2);
          if (anchor != null) {
            return (
              value: _shift(
                anchor.value,
                unit,
                link == 'before' ? -n.value : n.value,
              ),
              next: anchor.next,
            );
          }
        }
      }
    }

    final holiday = _holiday(i);
    if (holiday != null) {
      return (
        value: _upcoming(holiday.value.month, holiday.value.day),
        next: holiday.next,
      );
    }

    final numeric = _numericDate(i);
    if (numeric != null) return numeric;

    final monthDay = _monthDay(i);
    if (monthDay != null) {
      final (:month, :day) = monthDay.value;
      var next = monthDay.next;
      final comma = _at(next) == ',' ? next + 1 : next;
      final year = _num(comma);
      if (year != null && year >= 1970 && year <= 2200) {
        return (value: DateTime(year, month, day), next: comma + 1);
      }
      return (value: _upcoming(month, day), next: next);
    }

    // "27th"
    final day = _num(i);
    if (day != null && day >= 1 && day <= 31 && _isSuffix(i + 1)) {
      if (_weekdays.containsKey(_at(i + 2))) return null;
      var candidate = DateTime(_today.year, _today.month, day);
      for (var m = 0; candidate.day != day || candidate.isBefore(_today); m++) {
        candidate = DateTime(_today.year, _today.month + m + 1, day);
      }
      return (value: candidate, next: i + 2);
    }
    return null;
  }

  /// 2027-01-27, 27/1, 1/27/2027
  _Hit<DateTime>? _numericDate(int i) {
    final a = _num(i);
    final separator = _at(i + 1);
    final b = _num(i + 2);
    if (a == null || b == null || !_glued(i + 1) || !_glued(i + 2)) return null;
    if (separator == '-' && _t[i].text.length == 4) {
      final c = _num(i + 4);
      if (_at(i + 3) != '-' || c == null) return null;
      final value = DateTime(a, b, c);
      return value.month == b && value.day == c
          ? (value: value, next: i + 5)
          : null;
    }
    if (separator != '/') return null;
    // An impossible month settles the order regardless of the preference.
    final first = a > 12 || (dayFirst && b <= 12);
    final day = first ? a : b;
    final month = first ? b : a;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (_at(i + 3) == '/' && _glued(i + 3) && _num(i + 4) != null) {
      final raw = _num(i + 4)!;
      final year = raw < 100 ? 2000 + raw : raw;
      return (value: DateTime(year, month, day), next: i + 5);
    }
    return (value: _upcoming(month, day), next: i + 3);
  }

  _Hit<DateTime>? _relativeClock(int i) {
    var k = i;
    if (_at(k) == 'in' || _at(k) == '+') {
      k++;
    } else {
      return null;
    }
    final n = _count(k);
    final unit = n == null ? null : _units[_at(n.next)] ?? _short(n.next);
    if (n == null || (unit != 'minute' && unit != 'hour')) return null;
    final at = now.add(
      unit == 'hour' ? Duration(hours: n.value) : Duration(minutes: n.value),
    );
    return (
      value: DateTime(at.year, at.month, at.day, at.hour, at.minute),
      next: n.next + 1,
    );
  }

  String? _short(int i) => !_glued(i)
      ? null
      : switch (_at(i)) {
          'h' => 'hour',
          'm' => 'minute',
          _ => null,
        };

  // ------------------------------------------------------------------ times

  static const _dayparts = {
    'morning': 9 * 60,
    'afternoon': 12 * 60,
    'evening': 19 * 60,
    'night': 22 * 60,
  };

  /// A clock value: 9am, 9:30, 21:00, noon. `explicit` is false for a bare
  /// hour, which only counts after "at".
  _Hit<_Clock>? _clock(int i) {
    if (_at(i) == 'noon' || _at(i) == 'midday') {
      return (value: (minutes: 720, explicit: true), next: i + 1);
    }
    if (_at(i) == 'midnight') {
      return (value: (minutes: 0, explicit: true), next: i + 1);
    }
    var hour = _num(i);
    if (hour == null || _t[i].text.length > 2) return null;
    var next = i + 1;
    var minute = 0;
    var explicit = false;
    if (_at(next) == ':' && _glued(next) && _glued(next + 1)) {
      final m = _num(next + 1);
      if (m == null || m > 59 || _t[next + 1].text.length != 2) return null;
      minute = m;
      next += 2;
      explicit = true;
    }
    final marker = _at(next);
    if (marker == 'am' || marker == 'pm') {
      if (hour < 1 || hour > 12) return null;
      hour = hour % 12 + (marker == 'pm' ? 12 : 0);
      next++;
      explicit = true;
    }
    if (hour > 23) return null;
    return (
      value: (minutes: hour * 60 + minute, explicit: explicit),
      next: next,
    );
  }

  _Hit<_Clock>? _clockAt(int i) {
    final c = _clock(i);
    return c != null && c.value.explicit ? c : null;
  }

  /// A time with an optional range. Standalone times need a clear marker.
  _Hit<_Span>? _time(int i, {bool standalone = false}) {
    var k = i;
    if (!standalone && _at(k) == ',') k++;

    // "in the morning", "this evening", "at night"
    var part = k;
    if (_at(part) == 'in' && _at(part + 1) == 'the') {
      part += 2;
    } else if (_at(part) == 'at' && _at(part + 1) == 'night') {
      part += 1;
    } else if (standalone) {
      part = -1;
    }
    final daypart = part < 0 ? null : _dayparts[_at(part)];
    if (daypart != null) {
      return (value: (start: daypart, length: null), next: part + 1);
    }

    final marked = _at(k) == 'at' || _at(k) == '@' || _at(k) == 'from';
    if (marked) k++;

    final range = _range(k);
    if (range != null) return range;

    final clock = _clock(k);
    if (clock == null) return null;
    if (!clock.value.explicit && !(marked && _at(k - 1) != 'from')) return null;
    return (
      value: (start: clock.value.minutes, length: null),
      next: clock.next,
    );
  }

  /// "3pm-5pm", "3-5pm", "9:30 to 11"
  _Hit<_Span>? _range(int i) {
    final from = _clock(i);
    if (from == null) return null;
    if (!const {'-', '–', '—', 'to', 'until'}.contains(_at(from.next))) {
      return null;
    }
    final to = _clock(from.next + 1);
    if (to == null || (!from.value.explicit && !to.value.explicit)) return null;
    var start = from.value.minutes;
    final end = to.value.minutes;
    // "3-5pm" borrows the afternoon from its end.
    if (!from.value.explicit && start < 720 && start + 720 < end) start += 720;
    var length = end - start;
    if (length <= 0) length += 1440;
    return (value: (start: start, length: length), next: to.next);
  }

  /// "for 45min", "for 1h 30m"
  _Hit<int>? _duration(int i) {
    if (_at(i) != 'for') return null;
    return _span(i + 1);
  }

  _Hit<int>? _span(int i) {
    var total = 0;
    var next = i;
    while (true) {
      final n = _num(next) ?? _numberWords[_at(next)];
      if (n == null) break;
      final word = _at(next + 1);
      final unit = _units[word] ?? _short(next + 1);
      if (unit == 'hour') {
        total += n * 60;
      } else if (unit == 'minute') {
        total += n;
      } else {
        break;
      }
      next += 2;
    }
    return total == 0 ? null : (value: total, next: next);
  }
}
