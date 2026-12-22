import '../core/models.dart';
import '../data/store.dart';

class Habit {
  const Habit({
    required this.id,
    required this.name,
    this.icon = '🌱',
    this.days = const {1, 2, 3, 4, 5, 6, 7},
    this.target = 1,
    this.reminder,
    this.checks = const {},
    this.archived = false,
  });

  final String id;
  final String name;

  /// One emoji.
  final String icon;

  /// ISO weekdays on which the habit is due.
  final Set<int> days;

  /// Check-ins that complete a day.
  final int target;

  /// Minutes after midnight.
  final int? reminder;
  final Map<String, int> checks;
  final bool archived;

  bool isDue(DateTime day) => days.contains(day.weekday);
  int countOn(DateTime day) => checks[isoDate(day)] ?? 0;
  bool isDone(DateTime day) => countOn(day) >= target;

  /// Consecutive due days completed. An unfinished today does not break it.
  int streak(DateTime today) {
    if (days.isEmpty) return 0;
    var day = dateOnly(today);
    if (!isDone(day)) day = addDays(day, -1);
    var count = 0;
    for (var i = 0; i < 3660; i++, day = addDays(day, -1)) {
      if (!isDue(day)) continue;
      if (!isDone(day)) break;
      count++;
    }
    return count;
  }

  /// Share of due days completed over the last [span] days.
  double rate(DateTime today, int span) {
    var due = 0;
    var done = 0;
    for (var i = 0; i < span; i++) {
      final day = addDays(dateOnly(today), -i);
      if (!isDue(day)) continue;
      due++;
      if (isDone(day)) done++;
    }
    return due == 0 ? 0 : done / due;
  }

  Habit copyWith({
    String? name,
    String? icon,
    Set<int>? days,
    int? target,
    int? Function()? reminder,
    Map<String, int>? checks,
    bool? archived,
  }) => Habit(
    id: id,
    name: name ?? this.name,
    icon: icon ?? this.icon,
    days: days ?? this.days,
    target: target ?? this.target,
    reminder: reminder == null ? this.reminder : reminder(),
    checks: checks ?? this.checks,
    archived: archived ?? this.archived,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'icon': icon,
    'days': days.toList(),
    'target': target,
    'reminder': reminder,
    'checks': checks,
    'archived': archived,
  };

  static Habit fromJson(Json j) => Habit(
    id: j['id'] as String,
    name: j['name'] as String,
    icon: j['icon'] as String? ?? '🌱',
    days: ((j['days'] as List?) ?? const [1, 2, 3, 4, 5, 6, 7])
        .map((d) => (d as num).toInt())
        .toSet(),
    target: (j['target'] as num?)?.toInt() ?? 1,
    reminder: (j['reminder'] as num?)?.toInt(),
    checks: {
      for (final e in ((j['checks'] as Map?) ?? const {}).entries)
        '${e.key}': (e.value as num).toInt(),
    },
    archived: j['archived'] == true,
  );
}

extension Habits on AppStore {
  List<Habit> get habits => [
    for (final h in module('habits')['list'] as List? ?? const [])
      Habit.fromJson((h as Map).cast()),
  ];

  void saveHabit(Habit habit) {
    final list = habits;
    final at = list.indexWhere((h) => h.id == habit.id);
    at < 0 ? list.add(habit) : list[at] = habit;
    saveModule('habits', {
      'list': [for (final h in list) h.toJson()],
    });
  }

  void deleteHabit(String id) => saveModule('habits', {
    'list': [
      for (final h in habits)
        if (h.id != id) h.toJson(),
    ],
  });

  /// Adds a check-in, or clears the day once its target is already met.
  void checkHabit(Habit habit, DateTime day) {
    final key = isoDate(day);
    final count = habit.countOn(day);
    final checks = {...habit.checks};
    count >= habit.target ? checks.remove(key) : checks[key] = count + 1;
    saveHabit(habit.copyWith(checks: checks));
  }
}
