import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/day_layout.dart';
import '../../core/models.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/theme.dart';
import 'calendar_items.dart';

class WeekdayRow extends StatelessWidget {
  const WeekdayRow({super.key, required this.weekStart});
  final int weekStart;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Text(
                weekdayNames[(weekStart - 1 + i) % 7].substring(0, 3),
                textAlign: TextAlign.center,
                maxLines: 1,
                style: context.type.labelSmall,
              ),
            ),
        ],
      ),
    ),
  );
}

/// One month. Every cell lists its tasks and accepts dropped ones.
class MonthGrid extends StatelessWidget {
  const MonthGrid({
    super.key,
    required this.month,
    required this.selected,
    required this.weekStart,
    required this.items,
    required this.onSelect,
    required this.onOpen,
    required this.onAdd,
  });
  final DateTime month;
  final DateTime selected;
  final int weekStart;
  final CalendarItems items;
  final ValueChanged<DateTime> onSelect;

  /// A tap on the day that is already selected.
  final ValueChanged<DateTime> onOpen;
  final ValueChanged<DateTime> onAdd;

  @override
  Widget build(BuildContext context) {
    final start = monthGridStart(month, weekStart);
    final rows = monthGridRows(month, weekStart);
    return LayoutBuilder(
      builder: (context, box) {
        final height = box.maxHeight / rows;
        return Column(
          children: [
            for (var row = 0; row < rows; row++)
              SizedBox(
                height: height,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var column = 0; column < 7; column++)
                      Expanded(
                        child: _cell(
                          context,
                          addDays(start, row * 7 + column),
                          height,
                          column,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _cell(BuildContext context, DateTime day, double height, int column) {
    final c = context.ink;
    final inMonth = day.month == month.month;
    final isSelected = day == selected;
    final tasks = items.tasksOn(day);
    final events = items.eventsOn(day);
    final repeats = items.repeatsOn(day);
    final total = tasks.length + events.length + repeats.length;

    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4);
    final chip = scaler.scale(10) + 5.5;
    final room = max(0, ((height - 28) / (chip + 1.5)).floor());
    final visible = total <= room ? total : max(0, room - 1);

    final chips = <Widget>[
      for (final e in events) EventChip(e, height: chip),
      for (final t in tasks) TaskChip(t, height: chip),
      for (final t in repeats) TaskChip(t, height: chip, repeat: true),
    ];

    return DragTarget<Task>(
      onWillAcceptWithDetails: (d) => d.data.due?.day != day,
      onAcceptWithDetails: (d) {
        HapticFeedback.lightImpact();
        context.app.store.reschedule(d.data.id, day);
        onSelect(day);
      },
      builder: (context, incoming, _) => Semantics(
        button: true,
        selected: isSelected,
        label:
            '${weekdayNames[day.weekday - 1]} ${shortDate(day)}, '
            '${plural(tasks.length, 'task')}'
            '${events.isEmpty ? '' : ', ${plural(events.length, 'event')}'}',
        excludeSemantics: true,
        onLongPressHint: 'Add a task',
        child: InkWell(
          onTap: () => isSelected ? onOpen(day) : onSelect(day),
          onLongPress: () => onAdd(day),
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.press),
            decoration: BoxDecoration(
              color: incoming.isNotEmpty
                  ? c.accent.withValues(alpha: .12)
                  : isSelected
                  ? c.tint
                  : null,
              border: Border(
                top: BorderSide(color: c.line),
                left: column == 0 ? BorderSide.none : BorderSide(color: c.line),
              ),
            ),
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: scaler),
              child: ClipRect(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 25,
                      child: Center(
                        child: DayNumber(
                          day.day,
                          today: day == items.today,
                          selected: isSelected,
                          dim: !inMonth,
                          size: 22,
                        ),
                      ),
                    ),
                    if (inMonth || total > 0) ...chips.take(visible),
                    if (total > visible && height > 40)
                      Expanded(
                        child: Text(
                          '+${total - visible}',
                          textAlign: TextAlign.center,
                          style: context.type.labelSmall?.copyWith(
                            fontSize: 9.5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
