import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/device.dart';
import '../../core/models.dart';
import '../../core/quick_add.dart' show ReminderSpec;
import '../../integrations/calendar_bridge.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../common/theme.dart';
import 'calendar_items.dart' show eventTime;

/// Shows an event, and edits it when it was brought into the app.
Future<void> showEvent(BuildContext context, CalendarEvent e) =>
    showSheet<void>(
      context,
      (_) => e.key != null && e.writable ? _EditEvent(e) : _ReadEvent(e),
    );

/// The calendar an event belongs to, also after that is disconnected.
(String, String)? _origin(BuildContext context, CalendarEvent e) {
  final app = context.app;
  final key = e.key;
  if (key != null && app.events.isKept(key)) {
    final connected = app.calendars.isConnected(app.events.sourceOf(key));
    return (
      app.events.calendarName(key),
      connected ? 'Only in Cadence' : 'Kept in Cadence, not connected',
    );
  }
  for (final id in const ['google', 'icloud', 'apple']) {
    for (final c in app.calendars.calendarsOf(id)) {
      if (c.id == e.calendarId) return (c.name, c.account);
    }
  }
  return key == null ? null : (app.events.calendarName(key), 'Not connected');
}

void _makeTask(BuildContext context, CalendarEvent e) {
  final store = context.app.store;
  final messenger = ScaffoldMessenger.of(context);
  final id = store.addTask(content: e.title);
  store.reschedule(
    id,
    e.start,
    withTime: !e.allDay,
    minutes: e.allDay ? null : e.end.difference(e.start).inMinutes,
  );
  Navigator.of(context).pop();
  toastOn(messenger, 'Added', name: e.title);
}

class _Origin extends StatelessWidget {
  const _Origin(this.event);
  final CalendarEvent event;

  @override
  Widget build(BuildContext context) {
    final origin = _origin(context, event);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (event.place.isNotEmpty)
          Line(title: event.place, icon: LucideIcons.mapPin),
        if (origin != null)
          Line(
            title: origin.$1,
            subtitle: origin.$2,
            icon: LucideIcons.calendar,
            iconColor: shade(event.color),
          ),
      ],
    );
  }
}

/// The reminders of an event. They belong to this device, so they are kept at
/// once and also for calendars that cannot be changed.
class _Reminders extends StatelessWidget {
  const _Reminders(this.event);
  final CalendarEvent event;

  /// An event without a time counts from nine in the morning.
  String _before(BuildContext context, int minutes) {
    if (!event.allDay) return reminderText(minutes);
    final nine = context.time(DateTime(2000, 1, 1, 9));
    return switch (minutes) {
      0 => 'On the day at $nine',
      1440 => 'The day before at $nine',
      _ => '${duration(minutes)} before $nine on the day',
    };
  }

  String _text(BuildContext context, ReminderSpec r) => r.at == null
      ? _before(context, r.minutes!)
      : '${friendlyDay(dateOnly(r.at!), context.store.today)} '
            '${context.time(r.at!)}';

  Future<void> _add(BuildContext context, String key) {
    final app = context.app;
    void add(ReminderSpec r) {
      app.events.addReminder(key, event, r);
      go(app.notifier.requestPermission());
    }

    return showActions(context, 'Remind me', [
      for (final m in event.allDay ? const [0, 1440] : reminderChoices)
        SheetAction(
          _before(context, m),
          LucideIcons.bell,
          () => add(ReminderSpec.before(m)),
        ),
      SheetAction('At a date and time', LucideIcons.calendarClock, () async {
        final at = await pickReminderTime(context);
        if (at != null) add(ReminderSpec.at(at));
      }),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (!Device.hasNotices) return const SizedBox.shrink();
    final app = context.app;
    return ListenableBuilder(
      listenable: app.calendars,
      builder: (context, _) {
        final key = app.calendars.keyOf(event);
        if (key == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final r in app.events.remindersOf(key))
              Line(
                title: _text(context, r),
                subtitle: 'On this $deviceName',
                icon: LucideIcons.bell,
                trailing: QuietIcon(
                  LucideIcons.x,
                  label: 'Remove reminder',
                  size: 16,
                  color: context.ink.body,
                  onPressed: () => app.events.removeReminder(key, r),
                ),
              ),
            Line(
              title: 'Add a reminder',
              subtitle: event.isRepeating
                  ? 'For this one only, not its repeats'
                  : null,
              icon: LucideIcons.bell,
              onTap: () => _add(context, key),
            ),
          ],
        );
      },
    );
  }
}

class _ReadEvent extends StatelessWidget {
  const _ReadEvent(this.event);
  final CalendarEvent event;

  @override
  Widget build(BuildContext context) => SheetBody(
    title: event.title,
    children: [
      Line(
        title: eventTime(context, event),
        subtitle: friendlyDay(dateOnly(event.start), context.store.today),
        icon: LucideIcons.clock,
      ),
      _Reminders(event),
      _Origin(event),
      if (event.notes.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(event.notes, style: context.type.bodySmall),
        ),
      PlusAction(
        'Make a task from this',
        onPressed: () => _makeTask(context, event),
      ),
    ],
  );
}

class _EditEvent extends StatefulWidget {
  const _EditEvent(this.event);
  final CalendarEvent event;
  @override
  State<_EditEvent> createState() => _EditEventState();
}

class _EditEventState extends State<_EditEvent> {
  late final _title = TextEditingController(text: widget.event.title);
  late final _notes = TextEditingController(text: widget.event.notes);
  late DateTime _start = widget.event.start;
  late DateTime _end = widget.event.end;
  late bool _allDay = widget.event.allDay;

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _setAllDay(bool on) => setState(() {
    _allDay = on;
    if (!on && _start == dateOnly(_start)) {
      _start = _start.add(const Duration(hours: 9));
      _end = _start.add(const Duration(hours: 1));
    }
  });

  Future<void> _pickDay({required bool start}) async {
    final current = start ? _start : _end;
    final day = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(current.year - 20),
      lastDate: DateTime(current.year + 20),
    );
    if (day == null) return;
    _move(
      start,
      DateTime(day.year, day.month, day.day, current.hour, current.minute),
    );
  }

  Future<void> _pickTime({required bool start}) async {
    final current = start ? _start : _end;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null) return;
    _move(
      start,
      DateTime(
        current.year,
        current.month,
        current.day,
        time.hour,
        time.minute,
      ),
    );
  }

  /// Moving the start keeps the length; the end never comes before it.
  void _move(bool start, DateTime to) => setState(() {
    if (start) {
      _end = _end.add(to.difference(_start));
      _start = to;
    } else {
      _end = to;
    }
    if (_end.isBefore(_start)) {
      _end = _allDay ? _start : _start.add(const Duration(minutes: 30));
    }
  });

  void _save() {
    final event = widget.event;
    final app = context.app;
    app.events.edit(event.key!, (
      title: _title.text.trim().isEmpty ? event.title : _title.text.trim(),
      start: _start,
      end: _end,
      allDay: _allDay,
      notes: _notes.text,
    ));
    Navigator.of(context).pop();
    app.bridgeSoon();
  }

  Future<void> _delete() async {
    final app = context.app;
    final key = widget.event.key!;
    final calendar = app.events.calendarName(key);
    final ok = await confirm(
      context,
      title: 'Delete this event?',
      body: app.events.isKept(key)
          ? 'It is only kept in Cadence, so this cannot be undone.'
          : app.calendars.oneWay(app.events.sourceOf(key))
          ? 'It stays in the calendar $calendar. You can bring it back under '
                'Settings, Connected apps.'
          : 'It is also deleted from $calendar.',
      action: 'Delete event',
    );
    if (!ok || !mounted) return;
    app.events.remove(key);
    Navigator.of(context).pop();
    app.bridgeSoon();
  }

  Widget _when(String label, {required bool start}) {
    final value = start ? _start : _end;
    return Line(
      title: friendlyDay(dateOnly(value), context.store.today),
      subtitle: label,
      icon: start ? LucideIcons.clock : LucideIcons.clockArrowDown,
      onTap: () => _pickDay(start: start),
      trailing: _allDay
          ? null
          : Pick(
              label: context.time(value),
              onTap: () => _pickTime(start: start),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: 'Event',
    footer: BlockButton('Save', onPressed: _save),
    trailing: QuietIcon(
      LucideIcons.trash2,
      label: 'Delete event',
      onPressed: _delete,
    ),
    children: [
      TextField(
        controller: _title,
        style: context.type.titleMedium,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Title'),
      ),
      const Gap(8),
      SwitchLine(title: 'All day', value: _allDay, onChanged: _setAllDay),
      _when('Starts', start: true),
      _when('Ends', start: false),
      if (widget.event.isRepeating)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'This event repeats. Changes apply to this one only.',
            style: context.type.bodySmall,
          ),
        ),
      _Reminders(widget.event),
      _Origin(widget.event),
      TextField(
        controller: _notes,
        maxLines: null,
        minLines: 2,
        style: context.type.bodyMedium,
        decoration: const InputDecoration(hintText: 'Notes'),
      ),
      PlusAction(
        'Make a task from this',
        onPressed: () => _makeTask(context, widget.event),
      ),
    ],
  );
}
