import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../data/store.dart';
import '../../integrations/calendar_bridge.dart';
import '../../integrations/calendar_hub.dart';
import '../app_scope.dart';
import '../format.dart';
import '../kit.dart';
import '../pickers.dart';
import '../theme.dart';

/// What the calendar shows on each day, after the project filter.
class CalendarItems {
  CalendarItems(this.store, this.hub, {this.projectId, this.repeats = true});
  final AppStore store;
  final CalendarHub hub;
  final String? projectId;
  final bool repeats;

  DateTime get today => store.today;

  bool _fits(Task t) =>
      projectId == null || t.projectId == store.resolve(projectId!);

  List<Task> tasksOn(DateTime day) => store.tasksOn(day).where(_fits).toList();

  List<Task> get overdue => store.overdueTasks.where(_fits).toList();

  List<CalendarEvent> eventsOn(DateTime day) =>
      projectId == null ? hub.eventsOn(day) : const [];

  /// Later occurrences of repeating tasks, without the current one.
  List<Task> repeatsOn(DateTime day) {
    if (!repeats || day.isBefore(today)) return const [];
    // Whole quarters keep the number of cached ranges small.
    final from = DateTime(day.year, (day.month - 1) ~/ 3 * 3 + 1);
    final to = DateTime(from.year, from.month + 3, 0, 23, 59);
    return (store.projectedRepeats(from, to)[dateOnly(day)] ?? const [])
        .where((t) => _fits(t) && t.due!.day != dateOnly(day))
        .toList();
  }

  List<Task> get unscheduled =>
      store.tasks
          .where((t) => t.due == null && _fits(t) && !t.isUncompletable)
          .toList()
        ..sort((a, b) => a.priority.compareTo(b.priority));
}

String eventTime(BuildContext context, CalendarEvent e) => e.allDay
    ? e.end.isAfter(e.start)
          ? '${shortDate(e.start)} to ${shortDate(e.end)}'
          : 'All day'
    : '${context.time(e.start)} to ${context.time(e.end)}';

Future<void> showEvent(BuildContext context, CalendarEvent e) {
  final hub = context.app.calendars;
  final calendar = [
    ...hub.calendarsOf('apple'),
    ...hub.calendarsOf('google'),
  ].where((c) => c.id == e.calendarId).firstOrNull;
  return showSheet<void>(
    context,
    (sheet) => SheetBody(
      title: e.title,
      children: [
        Line(
          title: eventTime(context, e),
          subtitle: friendlyDay(dateOnly(e.start), context.store.today),
          icon: LucideIcons.clock,
        ),
        if (calendar != null)
          Line(
            title: calendar.name,
            subtitle: calendar.account,
            icon: LucideIcons.calendar,
            iconColor: Color(e.color),
          ),
        if (e.notes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(e.notes, style: context.type.bodySmall),
          ),
        PlusAction(
          'Make a task from this',
          onPressed: () {
            final store = context.app.store;
            final id = store.addTask(content: e.title);
            store.reschedule(
              id,
              e.start,
              withTime: !e.allDay,
              minutes: e.allDay ? null : e.end.difference(e.start).inMinutes,
            );
            Navigator.of(sheet).pop();
            toast(context, 'Added ${e.title}');
          },
        ),
      ],
    ),
  );
}

class DayNumber extends StatelessWidget {
  const DayNumber(
    this.day, {
    super.key,
    this.today = false,
    this.selected = false,
    this.dim = false,
    this.size = 26,
  });
  final int day;
  final bool today;
  final bool selected;
  final bool dim;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.state),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: today ? c.ink : null,
        border: selected && !today ? Border.all(color: c.ink) : null,
      ),
      child: MediaQuery.withNoTextScaling(
        child: Text(
          '$day',
          style: context.type.labelMedium?.copyWith(
            fontSize: size * .5,
            fontWeight: today || selected ? FontWeight.w700 : FontWeight.w500,
            color: today
                ? c.onInk
                : dim
                ? c.faint
                : c.ink,
          ),
        ),
      ),
    );
  }
}

/// A task as a small coloured label: month cells and the all-day row.
class TaskChip extends StatelessWidget {
  const TaskChip(
    this.task, {
    super.key,
    this.repeat = false,
    this.height,
    this.fontSize = 10,
    this.onTap,
  });
  final Task task;
  final bool repeat;
  final double? height;
  final double fontSize;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = projectColor(context.store.project(task.projectId));
    final chip = _Label(
      text: plain(task.title),
      color: color,
      height: height,
      fontSize: fontSize,
      faded: repeat,
      onTap: onTap,
    );
    if (repeat) return chip;
    return LongPressDraggable<Task>(
      data: task,
      delay: const Duration(milliseconds: 280),
      feedback: DragCard(task, width: 140, height: 34),
      childWhenDragging: Opacity(opacity: .3, child: chip),
      child: chip,
    );
  }
}

class EventChip extends StatelessWidget {
  const EventChip(
    this.event, {
    super.key,
    this.height,
    this.fontSize = 10,
    this.onTap,
  });
  final CalendarEvent event;
  final double? height;
  final double fontSize;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _Label(
    text: event.title,
    color: Color(event.color),
    height: height,
    fontSize: fontSize,
    outlined: true,
    onTap: onTap,
  );
}

class _Label extends StatelessWidget {
  const _Label({
    required this.text,
    required this.color,
    this.height,
    this.fontSize = 10,
    this.outlined = false,
    this.faded = false,
    this.onTap,
  });
  final String text;
  final Color color;
  final double? height;
  final double fontSize;
  final bool outlined;
  final bool faded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Opacity(
      opacity: faded ? .5 : 1,
      child: Container(
        height: height,
        margin: const EdgeInsets.only(bottom: 1.5, left: 1, right: 1),
        padding: const EdgeInsets.only(left: 3),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: outlined ? null : color.withValues(alpha: .15),
          border: Border(left: BorderSide(color: color, width: 2)),
        ),
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
          style: context.type.labelSmall?.copyWith(
            fontSize: fontSize,
            height: 1.15,
            color: context.ink.ink,
          ),
        ),
      ),
    ),
  );
}

/// What follows the finger while a task is dragged.
class DragCard extends StatelessWidget {
  const DragCard(
    this.task, {
    super.key,
    required this.width,
    required this.height,
  });
  final Task task;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    return Material(
      color: c.surface,
      elevation: 8,
      shadowColor: Colors.black45,
      child: Container(
        width: width,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(border: Border.all(color: c.ink, width: 1.5)),
        child: Text(
          plain(task.title),
          overflow: TextOverflow.ellipsis,
          maxLines: height > 40 ? 2 : 1,
          style: context.type.labelSmall?.copyWith(color: c.ink),
        ),
      ),
    );
  }
}

/// Tasks without a date, ready to be dragged onto a day or an hour.
class UnscheduledTray extends StatelessWidget {
  const UnscheduledTray({super.key, required this.tasks, required this.onAdd});
  final List<Task> tasks;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    return Container(
      width: double.infinity,
      height: 118,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.ink, width: 2.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Text(
              tasks.isEmpty
                  ? 'Every task has a date'
                  : 'Hold a task and drag it onto the calendar',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.type.labelMedium,
            ),
          ),
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              itemCount: tasks.length,
              itemBuilder: (_, i) {
                final t = tasks[i];
                final card = Container(
                  width: 150,
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: c.canvas,
                    border: Border(
                      left: BorderSide(
                        color: projectColor(context.store.project(t.projectId)),
                        width: 3,
                      ),
                      top: BorderSide(color: c.line),
                      right: BorderSide(color: c.line),
                      bottom: BorderSide(color: c.line),
                    ),
                  ),
                  child: Text(
                    plain(t.title),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: context.type.labelMedium?.copyWith(color: c.ink),
                  ),
                );
                return LongPressDraggable<Task>(
                  key: ValueKey(t.id),
                  data: t,
                  delay: const Duration(milliseconds: 220),
                  feedback: DragCard(t, width: 140, height: 44),
                  childWhenDragging: Opacity(opacity: .3, child: card),
                  child: Semantics(
                    button: true,
                    hint: 'Schedule',
                    child: GestureDetector(
                      onTap: () async {
                        final store = context.app.store;
                        final choice = await pickDue(context);
                        if (choice?.match != null) {
                          store.updateTask(t.id, {'due': choice!.match});
                        }
                      },
                      child: card,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
