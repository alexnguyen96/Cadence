import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../data/store.dart' show newUuid;
import '../../focus/habits.dart';
import '../common/app_scope.dart';
import 'focus_screen.dart' show NumberLine;
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart' show go;
import '../common/theme.dart';

class HabitsScreen extends StatelessWidget {
  const HabitsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final today = store.today;
    final habits = store.habits;
    final active = habits.where((h) => !h.archived).toList();
    final due = active.where((h) => h.isDue(today)).toList();
    final rest = active.where((h) => !h.isDue(today)).toList();
    final archived = habits.where((h) => h.archived).toList();
    return Screen(
      title: const TwoTone('Daily', 'habits'),
      subtitle: active.isEmpty
          ? null
          : '${due.where((h) => h.isDone(today)).length} of ${due.length} done today',
      actions: [
        QuietIcon(
          LucideIcons.plus,
          label: 'Add habit',
          onPressed: () => _edit(context),
        ),
      ],
      children: [
        if (active.isEmpty)
          EmptyState(
            first: 'Grow a',
            second: 'habit',
            body: 'Small things, done often. Habits stay on this $deviceName.',
            action: 'Add habit',
            onAction: () => _edit(context),
          ),
        for (final h in due) _HabitCard(h),
        if (rest.isNotEmpty) const Heading('Not', 'today'),
        for (final h in rest) _HabitCard(h),
        if (archived.isNotEmpty) ...[
          const Heading('Archived', ''),
          for (final h in archived)
            Line(
              title: h.name,
              leading: Text(h.icon),
              trailing: QuietIcon(
                LucideIcons.undo2,
                label: 'Restore ${h.name}',
                onPressed: () => store.saveHabit(h.copyWith(archived: false)),
              ),
            ),
        ],
      ],
    );
  }

  static Future<void> _edit(BuildContext context, [Habit? habit]) =>
      showSheet<void>(context, (_) => _HabitEditor(habit), tall: true);
}

class _HabitCard extends StatelessWidget {
  const _HabitCard(this.habit);
  final Habit habit;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final c = context.ink;
    final today = store.today;
    final streak = habit.streak(today);
    final rate = (habit.rate(today, 30) * 100).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LineCard(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
        onTap: () => HabitsScreen._edit(context, habit),
        child: Column(
          children: [
            Row(
              children: [
                Text(habit.icon, style: const TextStyle(fontSize: 24)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(habit.name, style: context.type.titleSmall),
                      Text(
                        [
                          streak == 0
                              ? 'Start a streak'
                              : '${plural(streak, 'day')} in a row',
                          '$rate% this month',
                          if (habit.target > 1)
                            '${habit.countOn(today)}/${habit.target} today',
                        ].join(', '),
                        style: context.type.bodySmall,
                      ),
                    ],
                  ),
                ),
                CheckRing(
                  done: habit.isDone(today),
                  size: 26,
                  label: habit.isDone(today)
                      ? 'Undo ${habit.name} for today'
                      : 'Check in ${habit.name}',
                  onTap: () => store.checkHabit(habit, today),
                ),
              ],
            ),
            const Gap(6),
            Row(
              children: [
                for (var i = 6; i >= 0; i--)
                  Expanded(
                    child: () {
                      final day = addDays(today, -i);
                      final done = habit.isDone(day);
                      final some = habit.countOn(day) > 0;
                      final isDue = habit.isDue(day);
                      return Semantics(
                        button: true,
                        checked: done,
                        label:
                            '${weekdayNames[day.weekday - 1]}'
                            '${isDue ? '' : ', day off'}',
                        excludeSemantics: true,
                        child: InkWell(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            store.checkHabit(habit, day);
                          },
                          child: SizedBox(
                            height: 48,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                MediaQuery.withNoTextScaling(
                                  child: Text(
                                    weekdayShort(day)[0],
                                    style: context.type.labelSmall,
                                  ),
                                ),
                                const Gap(4),
                                AnimatedContainer(
                                  duration: Motion.of(context, Motion.state),
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: done
                                        ? c.ink
                                        : some
                                        ? c.faint
                                        : null,
                                    border: Border.all(
                                      color: done || some
                                          ? Colors.transparent
                                          : isDue
                                          ? c.faint
                                          : c.line,
                                    ),
                                  ),
                                  child: done
                                      ? Icon(
                                          LucideIcons.check,
                                          size: 12,
                                          color: c.onInk,
                                        )
                                      : null,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }(),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HabitEditor extends StatefulWidget {
  const _HabitEditor(this.habit);
  final Habit? habit;
  @override
  State<_HabitEditor> createState() => _HabitEditorState();
}

class _HabitEditorState extends State<_HabitEditor> {
  late final _name = TextEditingController(text: widget.habit?.name);
  late String _icon = widget.habit?.icon ?? '🌱';
  late Set<int> _days = widget.habit?.days ?? {1, 2, 3, 4, 5, 6, 7};
  late int _target = widget.habit?.target ?? 1;
  late int? _reminder = widget.habit?.reminder;

  static const _icons = [
    '🌱', '📚', '🏋️', '👟', '💧', '🌙', '☀️', '❤️', '🧠', '🍎', '☕', '🎵', //
    '✏️', '💻', '🍃', '🎯', '🚲', '🧘', '🧹', '💊', '🗣️', '🐕', '🎨', '💰',
  ];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.app.store;
    final app = context.app;
    final habit = widget.habit;
    final h24 = context.h24;
    return SheetBody(
      title: habit == null ? 'New' : 'Edit',
      second: 'habit',
      trailing: habit == null
          ? null
          : QuietIcon(
              LucideIcons.ellipsis,
              label: 'Habit actions',
              onPressed: () => showActions(context, habit.name, [
                SheetAction('Archive', LucideIcons.archive, () {
                  store.saveHabit(habit.copyWith(archived: true));
                  Navigator.of(context).pop();
                }),
                SheetAction('Delete', LucideIcons.trash2, () async {
                  final navigator = Navigator.of(context);
                  if (await confirm(
                    context,
                    title: 'Delete ${habit.name}?',
                    body: 'Its whole history is deleted too.',
                    action: 'Delete habit',
                  )) {
                    store.deleteHabit(habit.id);
                    navigator.pop();
                  }
                }, danger: true),
              ]),
            ),
      footer: ListenableBuilder(
        listenable: _name,
        builder: (context, _) => BlockButton(
          'Save habit',
          onPressed: _name.text.trim().isEmpty || _days.isEmpty
              ? null
              : () {
                  store.saveHabit(
                    (habit ?? Habit(id: newUuid(), name: '')).copyWith(
                      name: _name.text.trim(),
                      icon: _icon,
                      days: _days,
                      target: _target,
                      reminder: () => _reminder,
                    ),
                  );
                  if (_reminder != null) go(app.notifier.requestPermission());
                  Navigator.of(context).pop();
                },
        ),
      ),
      children: [
        TextField(
          controller: _name,
          autofocus: habit == null,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Read for 20 minutes'),
        ),
        const Gap(12),
        Wrap(
          children: [
            for (final icon in _icons)
              Semantics(
                button: true,
                selected: icon == _icon,
                child: PressBox(
                  onTap: () => setState(() => _icon = icon),
                  fill: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: Corners.small,
                    side: BorderSide(
                      color: icon == _icon
                          ? context.ink.ink
                          : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: Text(icon, style: const TextStyle(fontSize: 20)),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const Gap(12),
        Text('On these days', style: context.type.labelMedium),
        const Gap(8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var d = 1; d <= 7; d++)
              Pick(
                label: weekdayNames[d - 1].substring(0, 3),
                selected: _days.contains(d),
                onTap: () => setState(
                  () => _days = _days.contains(d)
                      ? ({..._days}..remove(d))
                      : {..._days, d},
                ),
              ),
          ],
        ),
        NumberLine(
          'Times a day',
          _target,
          '',
          1,
          20,
          1,
          (v) => setState(() => _target = v),
        ),
        Line(
          title: 'Reminder',
          subtitle: _reminder == null
              ? 'Off'
              : clockTime(
                  DateTime(2000, 1, 1, _reminder! ~/ 60, _reminder! % 60),
                  h24: h24,
                ),
          icon: LucideIcons.bell,
          trailing: _reminder == null
              ? null
              : QuietIcon(
                  LucideIcons.x,
                  label: 'Remove reminder',
                  onPressed: () => setState(() => _reminder = null),
                ),
          onTap: () async {
            final picked = await showTimePicker(
              context: context,
              initialTime: _reminder == null
                  ? const TimeOfDay(hour: 9, minute: 0)
                  : TimeOfDay(hour: _reminder! ~/ 60, minute: _reminder! % 60),
            );
            if (picked != null) {
              setState(() => _reminder = picked.hour * 60 + picked.minute);
            }
          },
        ),
      ],
    );
  }
}
