import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/date_parser.dart';
import '../../core/models.dart';
import '../../data/store.dart';
import 'app_scope.dart';
import 'format.dart';
import 'kit.dart';
import 'theme.dart';

Color projectColor(Project? p) => shade(
  p == null || p.isInbox
      ? 0xFF6B6C73
      : todoistColors[p.color] ?? todoistColors['charcoal']!,
);
Color namedColor(String name) =>
    shade(todoistColors[name] ?? todoistColors['charcoal']!);

/// What a date sheet returns. [match] is null when the date was cleared.
class DateChoice {
  const DateChoice(this.match);
  final DateMatch? match;
}

DateMatch _match(DateTime d, {bool timed = false, int? minutes}) => DateMatch(
  start: 0,
  end: 0,
  text: timed ? '${isoDate(d)} ${clockTime(d, h24: true)}' : isoDate(d),
  date: d,
  hasTime: timed,
  durationMinutes: minutes,
);

DateMatch matchOf(Due due, int? minutes) => DateMatch(
  start: 0,
  end: due.string.length,
  text: due.string.isEmpty ? isoDate(due.date) : due.string,
  date: due.date,
  hasTime: due.hasTime,
  durationMinutes: minutes,
);

/// Date, time, length and repeat in one sheet, with free text on top.
Future<DateChoice?> pickDue(
  BuildContext context, {
  DateMatch? value,
  Due? due,
  int? minutes,
}) => showSheet<DateChoice>(
  context,
  (_) => _DueSheet(value: value, due: due, minutes: minutes),
  tall: true,
);

class _DueSheet extends StatefulWidget {
  const _DueSheet({this.value, this.due, this.minutes});
  final DateMatch? value;
  final Due? due;
  final int? minutes;
  @override
  State<_DueSheet> createState() => _DueSheetState();
}

class _DueSheetState extends State<_DueSheet> {
  final _text = TextEditingController();
  late DateTime? _day = widget.value?.date ?? widget.due?.date;
  late TimeOfDay? _time =
      (widget.value?.hasTime ?? widget.due?.hasTime ?? false)
      ? TimeOfDay.fromDateTime(_day!)
      : null;
  late int? _minutes = widget.value?.durationMinutes ?? widget.minutes;
  late String? _repeat = _initialRepeat();
  DateMatch? _typed;

  String? _initialRepeat() {
    if (widget.value?.recurrence != null) return widget.value!.dueString;
    final due = widget.due;
    return due != null && due.isRecurring ? due.string : null;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _parse(String text) {
    final match = context.store.dates.parse(text);
    setState(() {
      _typed = match;
      if (match?.date != null) {
        _day = match!.date;
        _time = match.hasTime ? TimeOfDay.fromDateTime(match.date!) : null;
        _minutes = match.durationMinutes ?? _minutes;
        _repeat = match.recurrence == null ? null : match.dueString;
      }
    });
  }

  void _edit(VoidCallback change) => setState(() {
    _typed = null;
    _text.clear();
    change();
  });

  /// The repeat phrase with the chosen time, ready for Todoist.
  DateMatch? _result() {
    if (_typed != null) return _typed;
    final day = _day;
    if (day == null) return null;
    final at = DateTime(
      day.year,
      day.month,
      day.day,
      _time?.hour ?? 0,
      _time?.minute ?? 0,
    );
    if (_repeat != null) {
      final clean = _repeat!.replaceFirst(
        RegExp(r'\s+(?:at\s+)?\d{1,2}(?::\d{2})?\s*(?:am|pm)?$'),
        '',
      );
      final phrase = _time == null
          ? clean
          : '$clean at ${clockTime(at, h24: true)}';
      final parsed = context.store.dates.parseExact(phrase);
      if (parsed?.recurrence != null) {
        return DateMatch(
          start: 0,
          end: phrase.length,
          text: phrase,
          date: at,
          hasTime: _time != null,
          recurrence: parsed!.recurrence,
          durationMinutes: _minutes,
        );
      }
    }
    return _match(at, timed: _time != null, minutes: _minutes);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final today = store.today;
    final weekend = addDays(
      today,
      (DateTime.saturday - today.weekday) % 7 == 0
          ? 7
          : (DateTime.saturday - today.weekday) % 7,
    );
    final monday = addDays(today, 8 - today.weekday);
    final day = _day ?? today;
    final repeats = [
      'every day',
      'every weekday',
      'every ${weekdayNames[day.weekday - 1].toLowerCase()}',
      'every 2 weeks',
      'every month on the ${day.day}${_ordinal(day.day)}',
      'every year on ${day.day} ${monthNames[day.month - 1].toLowerCase()}',
    ];
    final r = _result();
    return SheetBody(
      title: 'Pick a',
      second: 'date',
      trailing: _day == null
          ? null
          : TextButton(
              onPressed: () => Navigator.pop(context, const DateChoice(null)),
              child: const Text('Clear'),
            ),
      footer: BlockButton(
        r == null
            ? 'Choose a date'
            : 'Set ${friendlyDay(dateOnly(r.date!), today)}'
                  '${r.hasTime ? ' ${context.time(r.date!)}' : ''}',
        onPressed: r == null
            ? null
            : () => Navigator.pop(context, DateChoice(r)),
      ),
      children: [
        TextField(
          controller: _text,
          onChanged: _parse,
          decoration: InputDecoration(
            hintText: 'Type a date, like "every fri at 5pm for 1h"',
            prefixIcon: const Icon(LucideIcons.calendar, size: 18),
            suffixIcon: _text.text.isEmpty
                ? null
                : Icon(
                    _typed == null
                        ? LucideIcons.circleDashed
                        : LucideIcons.check,
                    size: 18,
                    semanticLabel: _typed == null
                        ? 'Not a date yet'
                        : 'Understood',
                  ),
          ),
        ),
        const Gap(12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, icon, date) in [
              ('Today', LucideIcons.sun, today),
              ('Tomorrow', LucideIcons.sunrise, addDays(today, 1)),
              ('Weekend', LucideIcons.sofa, weekend),
              ('Next week', LucideIcons.calendarRange, monday),
            ])
              Pick(
                label: label,
                icon: icon,
                selected: _day != null && dateOnly(_day!) == date,
                onTap: () => _edit(() => _day = date),
              ),
          ],
        ),
        const Gap(8),
        CalendarDatePicker(
          key: ValueKey(isoDate(day)),
          initialDate: day,
          currentDate: today,
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
          onDateChanged: (d) => _edit(() => _day = d),
        ),
        Line(
          title: 'Time',
          icon: LucideIcons.clock,
          subtitle: _time == null
              ? 'All day'
              : clockTime(
                  DateTime(2000, 1, 1, _time!.hour, _time!.minute),
                  h24: context.h24,
                ),
          trailing: _time == null
              ? null
              : QuietIcon(
                  LucideIcons.x,
                  label: 'Remove time',
                  onPressed: () => _edit(() {
                    _time = null;
                    _minutes = null;
                  }),
                ),
          onTap: () async {
            final h24 = context.h24;
            final picked = await showTimePicker(
              context: context,
              initialTime: _time ?? const TimeOfDay(hour: 9, minute: 0),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(alwaysUse24HourFormat: h24),
                child: child!,
              ),
            );
            if (picked != null) {
              _edit(() {
                _time = picked;
                _day ??= today;
              });
            }
          },
        ),
        if (_time != null) ...[
          const Gap(12),
          Text('Length', style: context.type.labelMedium),
          const Gap(8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in {
                15,
                30,
                45,
                60,
                90,
                120,
                ?_minutes,
              }.toList()..sort())
                Pick(
                  label: duration(m),
                  selected: _minutes == m,
                  onTap: () => _edit(() => _minutes = _minutes == m ? null : m),
                ),
            ],
          ),
        ],
        const Gap(12),
        Text('Repeat', style: context.type.labelMedium),
        const Gap(8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Pick(
              label: 'Never',
              selected: _repeat == null,
              onTap: () => _edit(() => _repeat = null),
            ),
            if (_repeat != null && !repeats.contains(_repeat))
              Pick(label: _repeat!, selected: true, onTap: () {}),
            for (final p in repeats)
              Pick(
                label: '${p[0].toUpperCase()}${p.substring(1)}',
                selected: _repeat == p,
                onTap: () => _edit(() {
                  _repeat = p;
                  _day ??= today;
                }),
              ),
          ],
        ),
      ],
    );
  }

  static String _ordinal(int n) => n >= 11 && n <= 13
      ? 'th'
      : const {1: 'st', 2: 'nd', 3: 'rd'}[n % 10] ?? 'th';
}

/// Returns the day, or null when dismissed. [cleared] runs on "Clear".
Future<DateTime?> pickDay(
  BuildContext context, {
  required String title,
  required String second,
  DateTime? value,
  VoidCallback? cleared,
}) {
  final today = context.store.today;
  return showSheet<DateTime>(
    context,
    (sheet) => SheetBody(
      title: title,
      second: second,
      trailing: value == null || cleared == null
          ? null
          : TextButton(
              onPressed: () {
                Navigator.pop(sheet);
                cleared();
              },
              child: const Text('Clear'),
            ),
      children: [
        CalendarDatePicker(
          initialDate: value ?? today,
          currentDate: today,
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
          onDateChanged: (d) => Navigator.pop(sheet, d),
        ),
      ],
    ),
  );
}

typedef Place = ({String projectId, String? sectionId});

/// Projects and their sections, with search and "create".
Future<Place?> pickPlace(BuildContext context, {String? projectId}) =>
    showSheet<Place>(context, (_) => _PlaceSheet(projectId), tall: true);

class _PlaceSheet extends StatefulWidget {
  const _PlaceSheet(this.current);
  final String? current;
  @override
  State<_PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends State<_PlaceSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final q = _query.trim().toLowerCase();
    bool fits(String name) => q.isEmpty || name.toLowerCase().contains(q);
    final inbox = store.project(store.inboxId);
    final exact = store.projects.any((p) => p.name.toLowerCase() == q);
    Widget row(Project p, int depth) => Line(
      title: p.name,
      icon: p.isInbox ? LucideIcons.inbox : LucideIcons.hash,
      iconColor: projectColor(p),
      indent: depth * 18,
      trailing: p.id == widget.current
          ? const Icon(LucideIcons.check, size: 18)
          : null,
      onTap: () =>
          Navigator.pop<Place>(context, (projectId: p.id, sectionId: null)),
    );
    return SheetBody(
      title: 'Move to',
      second: 'project',
      children: [
        TextField(
          onChanged: (v) => setState(() => _query = v),
          decoration: const InputDecoration(
            hintText: 'Find a project or section',
            prefixIcon: Icon(LucideIcons.search, size: 18),
          ),
        ),
        const Gap(8),
        if (inbox != null && fits('inbox')) row(inbox, 0),
        for (final e in store.projectTree) ...[
          if (fits(e.project.name)) row(e.project, q.isEmpty ? e.depth : 0),
          for (final s in store.sectionsOf(e.project.id))
            if (fits(s.name) || q.isNotEmpty && fits(e.project.name))
              Line(
                title: s.name,
                subtitle: q.isEmpty ? null : e.project.name,
                icon: LucideIcons.cornerDownRight,
                iconColor: context.ink.body,
                indent: (q.isEmpty ? e.depth : 0) * 18 + 18,
                onTap: () => Navigator.pop<Place>(context, (
                  projectId: e.project.id,
                  sectionId: s.id,
                )),
              ),
        ],
        if (q.isNotEmpty && !exact)
          PlusAction(
            'Create "${_query.trim()}"',
            onPressed: () {
              final id = store.addProject(name: _query.trim());
              Navigator.pop<Place>(context, (projectId: id, sectionId: null));
            },
          ),
      ],
    );
  }
}

Future<List<String>?> pickLabels(BuildContext context, List<String> value) =>
    showSheet<List<String>>(context, (_) => _LabelSheet(value));

class _LabelSheet extends StatefulWidget {
  const _LabelSheet(this.value);
  final List<String> value;
  @override
  State<_LabelSheet> createState() => _LabelSheetState();
}

class _LabelSheetState extends State<_LabelSheet> {
  late final _chosen = {...widget.value};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final q = _query.trim().replaceAll(' ', '_');
    final names = {
      ...store.labelNames,
      ..._chosen,
    }.where((n) => n.toLowerCase().contains(q.toLowerCase())).toList();
    return SheetBody(
      title: 'Choose',
      second: 'labels',
      footer: BlockButton(
        'Done',
        onPressed: () => Navigator.pop(context, _chosen.toList()),
      ),
      children: [
        TextField(
          onChanged: (v) => setState(() => _query = v),
          decoration: const InputDecoration(
            hintText: 'Find or create a label',
            prefixIcon: Icon(LucideIcons.tag, size: 18),
          ),
        ),
        const Gap(8),
        for (final name in names)
          Semantics(
            selected: _chosen.contains(name),
            child: Line(
              title: name,
              icon: LucideIcons.tag,
              iconColor: labelColor(store, name),
              trailing: _chosen.contains(name)
                  ? const Icon(LucideIcons.check, size: 18)
                  : null,
              onTap: () => setState(
                () => _chosen.contains(name)
                    ? _chosen.remove(name)
                    : _chosen.add(name),
              ),
            ),
          ),
        if (q.isNotEmpty &&
            !names.any((n) => n.toLowerCase() == q.toLowerCase()))
          PlusAction(
            'Create "$q"',
            onPressed: () {
              store.addLabel(q);
              setState(() {
                _chosen.add(q);
                _query = '';
              });
            },
          ),
      ],
    );
  }
}

Color labelColor(AppStore store, String name) => namedColor(
  store.labels.where((l) => l.name == name).firstOrNull?.color ?? 'charcoal',
);

Future<void> pickPriority(
  BuildContext context,
  int value,
  ValueChanged<int> onPicked,
) => showActions(context, 'Priority', [
  for (var p = 1; p <= 4; p++)
    SheetAction(
      p == 4 ? 'No priority' : 'Priority $p',
      LucideIcons.flag,
      () => onPicked(p),
      color: context.priorityColor(p),
      selected: p == value,
    ),
]);

/// Pomodoro estimate, 0 to 12.
Future<int?> pickEstimate(BuildContext context, int? value) => showSheet<int>(
  context,
  (sheet) => SheetBody(
    title: 'Focus',
    second: 'estimate',
    children: [
      Text(
        'How many focus rounds will this take?',
        style: sheet.type.bodySmall,
      ),
      const Gap(12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i <= 12; i++)
            Pick(
              label: i == 0 ? 'None' : '$i',
              selected: (value ?? 0) == i,
              onTap: () => Navigator.pop(sheet, i),
            ),
        ],
      ),
    ],
  ),
);

Future<String?> pickColor(BuildContext context, String value) =>
    showSheet<String>(
      context,
      (sheet) => SheetBody(
        title: 'Choose a',
        second: 'colour',
        children: [
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final e in todoistColors.entries)
                Semantics(
                  label: e.key.replaceAll('_', ' '),
                  button: true,
                  selected: e.key == value,
                  child: InkResponse(
                    onTap: () => Navigator.pop(sheet, e.key),
                    child: SizedBox.square(
                      dimension: 48,
                      child: Center(
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: Color(e.value),
                            shape: BoxShape.circle,
                          ),
                          child: e.key == value
                              ? const Icon(
                                  LucideIcons.check,
                                  size: 18,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );

/// Runs [action] when the returned future is not awaited by the caller.
void go(Future<void> action) => unawaited(action);

/// How long before its start a timed task or event reminds.
const reminderChoices = [0, 10, 30, 60, 1440];
String reminderText(int minutes) => switch (minutes) {
  0 => 'When it starts',
  1440 => '1 day before',
  _ => '${duration(minutes)} before',
};

/// Asks when a reminder should ring. Null without a day and a time.
Future<DateTime?> pickReminderTime(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final match = (await pickDue(context))?.match;
  if (match == null) return null;
  if (match.hasTime) return match.date;
  toastOn(messenger, 'Choose a time for the reminder');
  return null;
}
