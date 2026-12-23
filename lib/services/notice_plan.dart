import '../core/models.dart';
import '../data/store.dart';
import '../focus/focus_controller.dart';
import '../focus/habits.dart';
import '../integrations/event_store.dart';

class Notice {
  const Notice({
    required this.id,
    required this.at,
    required this.title,
    required this.body,
    required this.payload,
    this.inForeground = true,
  });
  final int id;
  final DateTime at;
  final String title;
  final String body;

  /// `focus`, `habits`, `today`, `task:id` or `event:key`.
  final String payload;
  final bool inForeground;

  @override
  String toString() => '$id|${at.toIso8601String()}|$title|$body';
}

/// iOS keeps at most 64 pending notifications per app.
const maxNotices = 60;

/// Stable across launches, unlike [Object.hashCode].
int _noticeId(String key) {
  var hash = 0x811c9dc5;
  for (final unit in key.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

String clockText(int minutes) =>
    '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';

String _startsIn(Duration time) => switch (time.inMinutes) {
  <= 0 => 'Starts now',
  < 120 && final minutes => 'Starts in $minutes min',
  < 2880 && final minutes => 'Starts in ${(minutes / 60).round()} hours',
  final minutes => 'Starts in ${(minutes / 1440).round()} days',
};

/// The soonest notifications to hand to iOS.
List<Notice> planNotices(
  AppStore store,
  FocusController focus, [
  EventStore? events,
]) {
  final now = store.clock();
  final out = <Notice>[];
  void add(
    String key,
    DateTime at,
    String title,
    String body,
    String payload, {
    bool inForeground = true,
  }) {
    if (!at.isAfter(now)) return;
    out.add(
      Notice(
        id: _noticeId(key),
        at: at,
        title: title,
        body: body,
        payload: payload,
        inForeground: inForeground,
      ),
    );
  }

  final hide = store.setting<bool>('hide_notices') == true;

  if (store.setting<bool>('notify_focus') != false) {
    for (final (i, end) in focus.upcoming().indexed) {
      add(
        'focus$i',
        end.at,
        end.phase == FocusPhase.work ? 'Focus complete' : 'Break is over',
        end.phase == FocusPhase.work
            ? (hide ? null : focus.task?.title) ?? 'Time for a break.'
            : 'Ready for the next round?',
        'focus',
        inForeground: false,
      );
    }
  }

  // Minutes before a timed task; a negative number turns this off.
  final auto = store.setting<num>('auto_reminder')?.toInt() ?? 0;
  for (final t in store.tasks) {
    final moments = <DateTime>{
      for (final r in store.remindersOf(t.id)) ?r.fireAt(t),
      if (auto >= 0 && t.due?.hasTime == true)
        t.due!.date.subtract(Duration(minutes: auto)),
    };
    for (final at in moments) {
      final due = t.due;
      add(
        'task${t.id}${at.millisecondsSinceEpoch}',
        at,
        hide ? 'Task reminder' : t.title,
        due == null || !due.hasTime
            ? (hide ? null : store.project(t.projectId)?.name) ?? 'Reminder'
            : _startsIn(due.date.difference(at)),
        'task:${t.id}',
      );
    }
  }

  // Events stay on the device after signing out, but are not shown then.
  if (events != null && store.mode != 'signed_out') {
    for (final (:key, :event, :reminders) in events.reminded) {
      for (final at in {
        for (final r in reminders) EventStore.ringAt(r, event),
      }) {
        add(
          'event$key${at.millisecondsSinceEpoch}',
          at,
          hide ? 'Event reminder' : event.title,
          !event.allDay
              ? _startsIn(event.start.difference(at))
              : switch (daysBetween(dateOnly(at), event.start)) {
                  <= 0 => 'Today',
                  1 => 'Tomorrow',
                  final days => 'In $days days',
                },
          'event:$key',
        );
      }
    }
  }

  for (final h in store.habits) {
    final minutes = h.reminder;
    if (minutes == null || h.archived) continue;
    for (var i = 0; i < 7; i++) {
      final day = addDays(store.today, i);
      if (!h.isDue(day) || h.isDone(day)) continue;
      add(
        'habit${h.id}${isoDate(day)}',
        DateTime(day.year, day.month, day.day, minutes ~/ 60, minutes % 60),
        hide ? 'Habit reminder' : '${h.icon} ${h.name}',
        h.streak(store.today) > 1
            ? 'Keep your ${h.streak(store.today)}-day streak going.'
            : 'Time for your habit.',
        'habits',
      );
    }
  }

  final digest = store.setting<num>('daily_plan')?.toInt();
  if (digest != null) {
    for (var i = 0; i < 3; i++) {
      final day = addDays(store.today, i);
      final count = store.tasksOn(day).length;
      add(
        'plan${isoDate(day)}',
        DateTime(day.year, day.month, day.day, digest ~/ 60, digest % 60),
        'Plan your day',
        count == 0
            ? 'Nothing scheduled yet.'
            : count == 1
            ? '1 task is scheduled.'
            : '$count tasks are scheduled.',
        'today',
      );
    }
  }

  out.sort((a, b) => a.at.compareTo(b.at));
  return out.length > maxNotices ? out.sublist(0, maxNotices) : out;
}
