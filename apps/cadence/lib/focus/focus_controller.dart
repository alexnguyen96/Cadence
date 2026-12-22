import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../data/store.dart';

enum FocusPhase { work, shortBreak, longBreak }

class FocusPreset {
  const FocusPreset({
    required this.id,
    required this.name,
    required this.work,
    required this.short,
    required this.long,
    this.every = 4,
    this.autoBreaks = true,
    this.autoWork = false,
    this.strict = false,
  });

  final String id;
  final String name;

  /// Minutes.
  final int work;
  final int short;
  final int long;

  /// Focus rounds before a long break.
  final int every;
  final bool autoBreaks;
  final bool autoWork;

  /// Strict sessions cannot be paused or skipped.
  final bool strict;

  int minutes(FocusPhase phase) => switch (phase) {
    FocusPhase.work => work,
    FocusPhase.shortBreak => short,
    FocusPhase.longBreak => long,
  };

  Json toJson() => {
    'id': id,
    'name': name,
    'work': work,
    'short': short,
    'long': long,
    'every': every,
    'auto_breaks': autoBreaks,
    'auto_work': autoWork,
    'strict': strict,
  };

  static FocusPreset fromJson(Json j) => FocusPreset(
    id: j['id'] as String,
    name: j['name'] as String,
    work: (j['work'] as num).toInt(),
    short: (j['short'] as num).toInt(),
    long: (j['long'] as num).toInt(),
    every: (j['every'] as num?)?.toInt() ?? 4,
    autoBreaks: j['auto_breaks'] != false,
    autoWork: j['auto_work'] == true,
    strict: j['strict'] == true,
  );

  /// The same starting presets as Pomodoist.
  static const defaults = [
    FocusPreset(id: 'classic', name: 'Classic', work: 25, short: 5, long: 15),
    FocusPreset(id: 'deep', name: 'Deep Work', work: 50, short: 10, long: 25),
    FocusPreset(
      id: 'sprint',
      name: 'Short Sprint',
      work: 15,
      short: 3,
      long: 10,
    ),
    FocusPreset(id: 'flow', name: 'Flow', work: 45, short: 8, long: 20),
  ];
}

/// A running or waiting interval. All times are wall-clock instants, so the
/// countdown stays right while the app is suspended or closed.
class ActiveFocus {
  const ActiveFocus({
    required this.phase,
    required this.round,
    required this.plannedSeconds,
    this.taskId,
    this.startedAt,
    this.pausedAt,
    this.pausedSeconds = 0,
    this.distractions = 0,
  });

  final FocusPhase phase;

  /// 1-based focus round within the current cycle.
  final int round;
  final int plannedSeconds;
  final String? taskId;

  /// Null while the interval waits to be started.
  final DateTime? startedAt;
  final DateTime? pausedAt;
  final int pausedSeconds;
  final int distractions;

  bool get isWaiting => startedAt == null;
  bool get isPaused => pausedAt != null;
  bool get isRunning => !isWaiting && !isPaused;

  int elapsed(DateTime now) {
    final start = startedAt;
    if (start == null) return 0;
    final until = pausedAt ?? now;
    return (until.difference(start).inSeconds - pausedSeconds).clamp(
      0,
      plannedSeconds,
    );
  }

  int remaining(DateTime now) => plannedSeconds - elapsed(now);

  DateTime? get endsAt => isRunning
      ? startedAt!.add(Duration(seconds: plannedSeconds + pausedSeconds))
      : null;

  ActiveFocus copyWith({
    String? Function()? taskId,
    DateTime? startedAt,
    DateTime? Function()? pausedAt,
    int? pausedSeconds,
    int? plannedSeconds,
    int? distractions,
  }) => ActiveFocus(
    phase: phase,
    round: round,
    plannedSeconds: plannedSeconds ?? this.plannedSeconds,
    taskId: taskId == null ? this.taskId : taskId(),
    startedAt: startedAt ?? this.startedAt,
    pausedAt: pausedAt == null ? this.pausedAt : pausedAt(),
    pausedSeconds: pausedSeconds ?? this.pausedSeconds,
    distractions: distractions ?? this.distractions,
  );

  Json toJson() => {
    'phase': phase.name,
    'round': round,
    'planned': plannedSeconds,
    'task': taskId,
    'started': startedAt?.toUtc().toIso8601String(),
    'paused': pausedAt?.toUtc().toIso8601String(),
    'paused_seconds': pausedSeconds,
    'distractions': distractions,
  };

  static ActiveFocus? fromJson(Object? raw) {
    if (raw is! Map) return null;
    DateTime? time(String key) =>
        DateTime.tryParse(raw[key] as String? ?? '')?.toLocal();
    return ActiveFocus(
      phase: FocusPhase.values.asNameMap()[raw['phase']] ?? FocusPhase.work,
      round: (raw['round'] as num?)?.toInt() ?? 1,
      plannedSeconds: (raw['planned'] as num?)?.toInt() ?? 1500,
      taskId: raw['task'] as String?,
      startedAt: time('started'),
      pausedAt: time('paused'),
      pausedSeconds: (raw['paused_seconds'] as num?)?.toInt() ?? 0,
      distractions: (raw['distractions'] as num?)?.toInt() ?? 0,
    );
  }
}

class FocusSession {
  const FocusSession(this.raw);
  final Json raw;
  String? get taskId => raw['task'] as String?;
  String get title => raw['title'] as String? ?? 'Focus';
  String? get projectId => raw['project'] as String?;
  DateTime get start => DateTime.parse(raw['start'] as String).toLocal();
  int get seconds => (raw['seconds'] as num).toInt();
  bool get completed => raw['completed'] == true;
  int get distractions => (raw['distractions'] as num?)?.toInt() ?? 0;
}

/// What the platform does when an interval changes.
abstract interface class FocusEffects {
  void started(FocusPhase phase);
  void paused();
  void resumed();
  void finished(FocusPhase phase);

  /// Nothing is counting down any more.
  void stopped();
}

class FocusController extends ChangeNotifier {
  FocusController(this.store, {this.effects}) {
    store.addListener(_storeChanged);
    store.remapListeners.add(_remap);
    _read();
  }

  final AppStore store;
  FocusEffects? effects;
  Timer? _ticker;
  ActiveFocus? _active;
  int _seenRevision = -1;

  /// Tells listeners about the time left once a minute instead of every second.
  bool everyMinute = false;
  int? _seenMinute;

  /// Set when a focus interval has just finished, for the celebration.
  FocusSession? justFinished;

  ActiveFocus? get active => _active;
  DateTime get now => store.clock();
  Json get _module => store.module('focus');

  List<FocusPreset> get presets {
    final saved = _module['presets'] as List?;
    return saved == null || saved.isEmpty
        ? FocusPreset.defaults
        : [for (final p in saved) FocusPreset.fromJson((p as Map).cast())];
  }

  FocusPreset get preset {
    final id = _module['preset'] as String?;
    return presets.where((p) => p.id == id).firstOrNull ?? presets.first;
  }

  List<FocusSession> get sessions => [
    for (final s in _module['sessions'] as List? ?? const [])
      FocusSession((s as Map).cast()),
  ];

  /// Picks up stored state after loading, signing in or restoring a backup.
  void reload() {
    _read();
    notifyListeners();
  }

  void _read() {
    _active = ActiveFocus.fromJson(_module['active']);
    _seenRevision = store.revision;
    _run();
  }

  void _storeChanged() {
    // Sign-out or a restored backup replaces the module underneath us.
    if (store.revision == _seenRevision) return;
    _seenRevision = store.revision;
    final stored = ActiveFocus.fromJson(_module['active']);
    if ((stored == null) != (_active == null)) {
      _active = stored;
      _run();
      notifyListeners();
    }
  }

  void _remap(String from, String to) {
    if (_active?.taskId == from) {
      _active = _active!.copyWith(taskId: () => to);
      _module['active'] = _active!.toJson();
    }
    for (final s in _module['sessions'] as List? ?? const []) {
      if ((s as Map)['task'] == from) s['task'] = to;
    }
  }

  void _write() {
    store.saveModule('focus', {..._module, 'active': _active?.toJson()});
    _seenRevision = store.revision;
    _run();
    notifyListeners();
  }

  void _run() {
    _ticker?.cancel();
    if (_active?.isRunning != true) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    tick();
  }

  Task? get task =>
      _active?.taskId == null ? null : store.task(_active!.taskId!);

  /// Settles every interval that ended, including several that ran out while
  /// the app was closed.
  void tick() {
    var guard = 0;
    while (_active?.isRunning == true && guard++ < 50) {
      final end = _active!.endsAt!;
      if (end.isAfter(now)) break;
      _finish(at: end, completed: true);
    }
    final left = _active?.remaining(now);
    final minute = left == null ? null : (left / 60).ceil();
    if (everyMinute && minute == _seenMinute) return;
    _seenMinute = minute;
    notifyListeners();
  }

  void usePreset(String id) {
    store.saveModule('focus', {..._module, 'preset': id});
    if (_active?.isWaiting == true || _active == null) {
      final current = _active;
      _active = ActiveFocus(
        phase: FocusPhase.work,
        round: 1,
        plannedSeconds: preset.work * 60,
        taskId: current?.taskId,
      );
      _write();
    }
  }

  void savePreset(FocusPreset value) {
    final list = [...presets];
    final at = list.indexWhere((p) => p.id == value.id);
    at < 0 ? list.add(value) : list[at] = value;
    store.saveModule('focus', {
      ..._module,
      'presets': [for (final p in list) p.toJson()],
      'preset': value.id,
    });
    if (_active == null || _active!.isWaiting) usePreset(value.id);
    notifyListeners();
  }

  void deletePreset(String id) {
    final list = presets.where((p) => p.id != id).toList();
    if (list.isEmpty) return;
    store.saveModule('focus', {
      ..._module,
      'presets': [for (final p in list) p.toJson()],
    });
    notifyListeners();
  }

  /// Chooses what to work on without starting.
  void select(String? taskId) {
    final current = _active;
    _active = current == null
        ? ActiveFocus(
            phase: FocusPhase.work,
            round: 1,
            plannedSeconds: preset.work * 60,
            taskId: taskId,
          )
        : current.copyWith(taskId: () => taskId);
    _write();
  }

  void start({String? taskId}) {
    final current = _active;
    if (current?.isPaused == true && taskId == null) return resume();
    if (current?.isRunning == true && taskId == null) return;
    final base = current != null && current.isWaiting
        ? current
        : ActiveFocus(
            phase: FocusPhase.work,
            round: 1,
            plannedSeconds: preset.work * 60,
            taskId: current?.taskId,
          );
    if (current != null && !current.isWaiting && taskId != null) {
      // Switching task mid-interval records the time already spent.
      _record(current, now, completed: false);
    }
    _active = base.copyWith(
      taskId: taskId == null ? null : () => taskId,
      startedAt: now,
      pausedAt: () => null,
      pausedSeconds: 0,
      distractions: 0,
    );
    justFinished = null;
    effects?.started(_active!.phase);
    _write();
  }

  void pause() {
    if (_active?.isRunning != true || preset.strict) return;
    _active = _active!.copyWith(pausedAt: () => now);
    effects?.paused();
    _write();
  }

  void resume() {
    final a = _active;
    if (a == null || !a.isPaused) return;
    _active = a.copyWith(
      pausedAt: () => null,
      pausedSeconds: a.pausedSeconds + now.difference(a.pausedAt!).inSeconds,
    );
    effects?.resumed();
    _write();
  }

  void extend(int minutes) {
    final a = _active;
    if (a == null) return;
    _active = a.copyWith(plannedSeconds: a.plannedSeconds + minutes * 60);
    _write();
  }

  void logDistraction() {
    final a = _active;
    if (a == null || a.isWaiting || a.phase != FocusPhase.work) return;
    _active = a.copyWith(distractions: a.distractions + 1);
    _write();
  }

  /// Ends the interval now. The time spent still counts.
  void skip() {
    if (_active == null ||
        (preset.strict &&
            _active!.phase == FocusPhase.work &&
            _active!.isRunning)) {
      return;
    }
    _finish(at: now, completed: _active!.phase != FocusPhase.work);
    notifyListeners();
  }

  void stop() {
    final a = _active;
    if (a == null) return;
    if (!a.isWaiting) _record(a, now, completed: false);
    _active = null;
    effects?.stopped();
    _write();
  }

  void _finish({required DateTime at, required bool completed}) {
    final a = _active!;
    if (a.phase == FocusPhase.work && !a.isWaiting) {
      final session = _record(a, at, completed: completed);
      if (completed) justFinished = session;
    }
    // An interval that ran out while the app was closed ends silently here:
    // its notification has already been shown.
    if (completed && !a.isWaiting && now.difference(at).inSeconds < 5) {
      effects?.finished(a.phase);
    }

    final p = preset;
    final (next, round) = _after(a.phase, a.round);
    final auto = _isAuto(next);
    _active = ActiveFocus(
      phase: next,
      round: round,
      plannedSeconds: p.minutes(next) * 60,
      taskId: a.taskId,
      startedAt: auto && completed ? at : null,
    );
    if (_active!.isWaiting) effects?.stopped();
    _write();
  }

  (FocusPhase, int) _after(FocusPhase phase, int round) =>
      phase == FocusPhase.work
      ? (
          round >= preset.every ? FocusPhase.longBreak : FocusPhase.shortBreak,
          round,
        )
      : (FocusPhase.work, phase == FocusPhase.longBreak ? 1 : round + 1);

  bool _isAuto(FocusPhase phase) =>
      phase == FocusPhase.work ? preset.autoWork : preset.autoBreaks;

  /// When the running interval ends, and the ones that follow by themselves.
  /// Used to schedule notifications ahead of time.
  List<({DateTime at, FocusPhase phase})> upcoming({int limit = 8}) {
    final a = _active;
    var at = a?.endsAt;
    if (a == null || at == null) return const [];
    final out = [(at: at, phase: a.phase)];
    var phase = a.phase;
    var round = a.round;
    while (out.length < limit) {
      (phase, round) = _after(phase, round);
      if (!_isAuto(phase)) break;
      at = at!.add(Duration(minutes: preset.minutes(phase)));
      out.add((at: at, phase: phase));
    }
    return out;
  }

  FocusSession? _record(ActiveFocus a, DateTime at, {required bool completed}) {
    if (a.phase != FocusPhase.work) return null;
    final seconds = a.elapsed(at);
    if (seconds < 30) return null;
    final t = a.taskId == null ? null : store.task(a.taskId!);
    final session = <String, dynamic>{
      'id': newUuid(),
      'task': t?.id ?? a.taskId,
      'title': t?.title ?? 'Focus',
      'project': t?.projectId,
      'start': a.startedAt!.toUtc().toIso8601String(),
      'seconds': seconds,
      'completed': completed,
      'distractions': a.distractions,
    };
    store.saveModule('focus', {
      ..._module,
      'sessions': [...(_module['sessions'] as List? ?? const []), session],
    });
    if (t != null) {
      store.setLocal(t.id, {
        'focus_seconds': t.focusSeconds + seconds,
        if (completed) 'focus_count': t.focusCount + 1,
      });
    }
    return FocusSession(session);
  }

  void deleteSession(String id) {
    store.saveModule('focus', {
      ..._module,
      'sessions': [
        for (final s in _module['sessions'] as List? ?? const [])
          if ((s as Map)['id'] != id) s,
      ],
    });
    notifyListeners();
  }

  // ------------------------------------------------------------ statistics

  Iterable<FocusSession> between(DateTime from, DateTime to) =>
      sessions.where((s) => !s.start.isBefore(from) && s.start.isBefore(to));

  int secondsOn(DateTime day) => between(
    dateOnly(day),
    addDays(dateOnly(day), 1),
  ).fold(0, (sum, s) => sum + s.seconds);

  int completedOn(DateTime day) => between(
    dateOnly(day),
    addDays(dateOnly(day), 1),
  ).where((s) => s.completed).length;

  @override
  void dispose() {
    _ticker?.cancel();
    store.removeListener(_storeChanged);
    store.remapListeners.remove(_remap);
    super.dispose();
  }
}
