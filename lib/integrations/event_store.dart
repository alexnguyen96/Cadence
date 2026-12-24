import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../core/quick_add.dart' show ReminderSpec;
import '../data/storage_base.dart';
import '../data/store.dart' show newUuid;
import 'calendar_bridge.dart';

/// Calendar events kept in the app. They stay after their calendar is
/// disconnected, until the user deletes them.
///
/// They live in a file of their own, because years of appointments would slow
/// down every save of the task list.
class EventStore extends ChangeNotifier {
  EventStore(this.storage, {this.saveDelay = const Duration(seconds: 1)});

  final Storage storage;
  final Duration saveDelay;

  /// Whether changes to events of a source stay in the app instead of going to
  /// its calendar. Such a change keeps the mark `here` for good, so it does
  /// not go out later either.
  bool Function(String source) staysHere = (_) => false;

  final _events = <String, Json>{};

  /// Reminders under the key of their event: minutes before it, or a moment.
  /// They stay on the device. An event that is only shown is copied along with
  /// its reminders, so they also ring before its calendar was read.
  final _reminders = <String, Json>{};
  Map<DateTime, List<CalendarEvent>>? _days;
  Timer? _timer;

  static const _file = 'events';

  Future<void> load() async {
    final text = await storage.read(_file);
    if (text != null) {
      try {
        final data = (jsonDecode(text) as Map).cast<String, dynamic>();
        for (final e in (data['events'] as Map).entries) {
          _events['${e.key}'] = {...(e.value as Map).cast<String, dynamic>()};
        }
        for (final r in (data['reminders'] as Map? ?? const {}).entries) {
          _reminders['${r.key}'] = {
            ...(r.value as Map).cast<String, dynamic>(),
          };
        }
      } catch (_) {
        await storage.write('$_file-damaged', text);
      }
    }
    _days = null;
    notifyListeners();
  }

  void _changed() {
    _days = null;
    notifyListeners();
    _timer?.cancel();
    if (saveDelay == Duration.zero) return;
    _timer = Timer(saveDelay, () => unawaited(save()));
  }

  Future<void> save() {
    _timer?.cancel();
    return storage.write(
      _file,
      jsonEncode({'version': 1, 'events': _events, 'reminders': _reminders}),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // --------------------------------------------------------------- reading

  static String keyOf(String source, CalendarEvent e) =>
      '$source/${e.calendarId}/${e.id}';

  CalendarEvent _view(String? key, Json e) => CalendarEvent(
    key: key,
    id: e['id'] as String,
    calendarId: e['calendar'] as String,
    title: e['title'] as String,
    start: DateTime.parse(e['start'] as String),
    end: DateTime.parse(e['end'] as String),
    allDay: e['all_day'] == true,
    color: (e['color'] as num?)?.toInt() ?? 0xFF9A9AA0,
    notes: e['notes'] as String? ?? '',
    place: e['place'] as String? ?? '',
    isRepeating: e['repeating'] == true,
    // Without its calendar an event belongs to the app alone.
    writable: e['writable'] != false || e['kept'] == true,
  );

  Iterable<MapEntry<String, Json>> _of(String source) =>
      _events.entries.where((e) => e.value['source'] == source);

  Iterable<CalendarEvent> get all sync* {
    for (final e in _events.entries) {
      if (e.value['deleted'] != true) yield _view(e.key, e.value);
    }
  }

  CalendarEvent? event(String key) {
    final e = _events[key];
    return e == null || e['deleted'] == true ? null : _view(key, e);
  }

  String calendarName(String key) => _events[key]?['calendar_name'] ?? '';
  String sourceOf(String key) => _events[key]?['source'] ?? '';
  bool isKept(String key) => _events[key]?['kept'] == true;

  int count(String source) =>
      _of(source).where((e) => e.value['deleted'] != true).length;
  int keptCount(String source) =>
      _of(source).where((e) => e.value['kept'] == true).length;

  List<CalendarEvent> on(DateTime day) =>
      (_days ??= _byDay())[dateOnly(day)] ?? const [];

  Map<DateTime, List<CalendarEvent>> _byDay() {
    final out = <DateTime, List<CalendarEvent>>{};
    for (final event in all) {
      for (final day in event.days) {
        (out[day] ??= []).add(event);
      }
    }
    return out;
  }

  // --------------------------------------------------------------- editing

  static Json _times(DateTime start, DateTime end, bool allDay) => {
    'start': isoDateTime(allDay ? dateOnly(start) : start),
    'end': isoDateTime(allDay ? dateOnly(end) : end),
    'all_day': allDay,
  };

  /// Changes an event in the app. A connected calendar gets it on the next
  /// sync.
  void edit(String key, EventDraft draft) {
    final e = _events[key];
    if (e == null) return;
    final next = {
      'title': draft.title,
      'notes': draft.notes,
      ..._times(draft.start, draft.end, draft.allDay),
    };
    final changed = {
      ...?(e['changed'] as List?)?.cast<String>(),
      if (next['title'] != e['title']) 'title',
      if (next['notes'] != e['notes']) 'notes',
      if (['start', 'end', 'all_day'].any((k) => next[k] != e[k])) 'time',
    };
    if (changed.isEmpty) return;
    e
      ..addAll(next)
      ..['changed'] = changed.toList();
    _markPlace(e);
    _changed();
  }

  void _markPlace(Json e) =>
      staysHere(e['source'] as String) ? e['here'] = true : e.remove('here');

  void remove(String key) {
    final e = _events[key];
    if (e == null) return;
    if (e['kept'] == true) {
      _events.remove(key);
      _reminders.remove(key);
    } else {
      e['deleted'] = true;
      _markPlace(e);
    }
    _changed();
  }

  /// Adds an event that only the app has. Returns its key.
  String addOwn(String source, CalendarInfo calendar, EventDraft draft) {
    final id = 'own-${newUuid()}';
    final key = '$source/${calendar.id}/$id';
    _events[key] = {
      'id': id,
      'source': source,
      'calendar': calendar.id,
      'calendar_name': calendar.name,
      'color': calendar.color,
      'title': draft.title,
      'notes': draft.notes,
      ..._times(draft.start, draft.end, draft.allDay),
      'kept': true,
      'own': true,
    };
    _changed();
    return key;
  }

  // ------------------------------------------------------------- reminders

  static Object _code(ReminderSpec r) => r.minutes ?? isoDateTime(r.at!);

  static List<ReminderSpec> _specs(Json? entry) => [
    for (final r in entry?['list'] as List? ?? const [])
      r is num
          ? ReminderSpec.before(r.toInt())
          : ReminderSpec.at(DateTime.parse('$r')),
  ];

  static Json _copy(CalendarEvent e) => {
    'id': e.id,
    'calendar': e.calendarId,
    'title': e.title,
    'notes': e.notes,
    'place': e.place,
    'color': e.color,
    'repeating': e.isRepeating,
    ..._times(e.start, e.end, e.allDay),
  };

  /// When a reminder rings. An event that takes all day counts from nine in
  /// the morning.
  static DateTime ringAt(ReminderSpec r, CalendarEvent e) =>
      r.at ??
      (e.allDay
          ? DateTime(e.start.year, e.start.month, e.start.day, 9, -r.minutes!)
          : e.start.subtract(Duration(minutes: r.minutes!)));

  List<ReminderSpec> remindersOf(String key) => _specs(_reminders[key]);

  /// Adds a reminder to an event, which may also be one that is only shown.
  void addReminder(String key, CalendarEvent event, ReminderSpec reminder) {
    final entry = _reminders[key] ??= {
      'list': <dynamic>[],
      if (!_events.containsKey(key)) 'event': _copy(event),
    };
    final list = entry['list'] as List;
    if (list.contains(_code(reminder))) return;
    list.add(_code(reminder));
    _changed();
  }

  void removeReminder(String key, ReminderSpec reminder) {
    final list = _reminders[key]?['list'] as List?;
    if (list == null || !list.remove(_code(reminder))) return;
    if (list.isEmpty) _reminders.remove(key);
    _changed();
  }

  /// The event behind a reminder as it is now, unless it is gone.
  CalendarEvent? remindedEvent(String key) {
    if (_events.containsKey(key)) return event(key);
    final copy = _reminders[key]?['event'] as Map?;
    return copy == null ? null : _view(null, copy.cast());
  }

  Iterable<({String key, CalendarEvent event, List<ReminderSpec> reminders})>
  get reminded sync* {
    for (final r in _reminders.entries) {
      final event = remindedEvent(r.key);
      if (event == null) continue;
      yield (key: r.key, event: event, reminders: _specs(r.value));
    }
  }

  /// Takes over changes of events that are only shown, as far as they have
  /// reminders. [shown] is everything [calendars] have between [from] and [to].
  /// Reminders of events that are not shown any more keep quiet.
  void follow(
    String source, [
    Iterable<CalendarEvent> shown = const [],
    Set<String> calendars = const {},
    DateTime? from,
    DateTime? to,
  ]) {
    final entries = [
      for (final r in _reminders.entries)
        if (r.key.startsWith('$source/') && !_events.containsKey(r.key)) r,
    ];
    if (entries.isEmpty) return;
    final now = {for (final e in shown) keyOf(source, e): e};
    var changed = false;
    for (final MapEntry(:key, value: entry) in entries) {
      final old = (entry['event'] as Map?)?.cast<String, dynamic>();
      final next = switch (now[key]) {
        final event? => _copy(event),
        _
            when old == null ||
                !calendars.contains(old['calendar']) ||
                _inside(old, from, to) =>
          null,
        _ => old,
      };
      if (mapEquals(old, next)) continue;
      next == null ? entry.remove('event') : entry['event'] = next;
      changed = true;
    }
    if (changed) _changed();
  }

  void _passOn(String from, String? to) {
    final entry = _reminders.remove(from);
    if (entry != null && to != null) _reminders[to] ??= entry;
  }

  static bool _isHidden(Json e) => e['deleted'] == true && e['here'] == true;

  /// Events deleted in the app that their calendar still has.
  int hiddenCount(String source) =>
      _of(source).where((e) => _isHidden(e.value)).length;

  void bringBack(String source) {
    for (final e in _of(source)) {
      if (!_isHidden(e.value)) continue;
      e.value.remove('deleted');
      if (e.value['changed'] == null) e.value.remove('here');
    }
    _changed();
  }

  /// Keeps changes the calendar has not seen yet in the app.
  void holdBack(String source) {
    for (final e in _of(source)) {
      if (e.value['changed'] != null || e.value['deleted'] == true) {
        e.value['here'] = true;
      }
    }
    _changed();
  }

  // --------------------------------------------------------------- syncing

  /// Edits of a calendar that its service has not seen yet.
  List<
    ({CalendarEvent event, EventDraft draft, Set<String> changed, bool gone})
  >
  waiting(String source, String calendar) => [
    for (final e in _of(source))
      if (e.value['calendar'] == calendar &&
          e.value['here'] != true &&
          e.value['own'] != true &&
          (e.value['changed'] != null || e.value['deleted'] == true))
        () {
          final event = _view(e.key, e.value);
          return (
            event: event,
            draft: event.draft,
            changed: {...?(e.value['changed'] as List?)?.cast<String>()},
            gone: e.value['deleted'] == true,
          );
        }(),
  ];

  /// The service has this edit now, or refused it for good. An edit made while
  /// [sent] was under way still has to go out.
  void settled(String key, {EventDraft? sent, bool drop = false}) {
    final e = _events[key];
    if (e == null) return;
    if (e['deleted'] == true || drop) {
      _events.remove(key);
      if (e['deleted'] == true) _reminders.remove(key);
    } else if (sent == null || sent == _view(key, e).draft) {
      e.remove('changed');
    }
    _changed();
  }

  /// The iPhone reads iCloud too, so events kept from one of these may come
  /// back through the other.
  static const _sameEvents = {'apple', 'icloud'};

  /// Takes over what a calendar reported. Returns the keys of kept events that
  /// came back under a new one.
  Set<String> merge(String source, CalendarInfo calendar, EventPull pull) {
    final seen = <String>{};
    final replaced = <String>{};
    final fresh = <String, String>{};
    // The same account can come back under other ids, through iOS or directly.
    String look(Json e) => '${e['title']}|${e['start']}|${e['end']}';
    final sources = _sameEvents.contains(source) ? _sameEvents : {source};
    final kept = <String, List<String>>{};
    for (final e in _events.entries) {
      if (e.value['kept'] == true &&
          e.value['changed'] == null &&
          sources.contains(e.value['source'])) {
        (kept[look(e.value)] ??= []).add(e.key);
      }
    }
    for (final event in pull.events) {
      final key = keyOf(source, event);
      seen.add(key);
      // The event itself is here now.
      _reminders[key]?.remove('event');
      final old = _events[key];
      final changed = old?['changed'] as List? ?? const [];
      final next = _events[key] = {
        'id': event.id,
        'source': source,
        'calendar': calendar.id,
        'calendar_name': calendar.name,
        'color': event.color,
        'writable': calendar.writable && event.writable,
        'title': event.title,
        'notes': event.notes,
        if (event.place.isNotEmpty) 'place': event.place,
        'repeating': event.isRepeating,
        ..._times(event.start, event.end, event.allDay),
        // What was changed here stays; the rest follows the calendar.
        for (final field in [
          'changed',
          'deleted',
          'here',
          if (changed.contains('title')) 'title',
          if (changed.contains('notes')) 'notes',
          if (changed.contains('time')) ...['start', 'end', 'all_day'],
        ])
          field: ?old?[field],
      };
      if (next['deleted'] == true) continue;
      if (old == null) fresh[look(next)] = key;
      final twins = kept[look(next)];
      if (twins == null || twins.remove(key) || twins.isEmpty) continue;
      final twin = twins.removeLast();
      if (_events.containsKey(twin)) {
        _events.remove(twin);
        _passOn(twin, key);
        replaced.add(twin);
      }
    }
    final gone = {
      for (final e in _of(source))
        if (e.value['calendar'] == calendar.id &&
            !seen.contains(e.key) &&
            e.value['kept'] != true &&
            (pull.gone.contains(e.value['id']) ||
                pull.gone.contains('${e.value['id']}'.split('#').first) ||
                (pull.isFull && _inside(e.value, pull.from, pull.to))))
          e.key,
    };
    if (seen.isEmpty && gone.isEmpty) return replaced;
    for (final key in gone) {
      // iCloud can give an event another id after its first sync.
      _passOn(key, fresh[look(_events.remove(key)!)]);
    }
    _changed();
    return replaced;
  }

  static bool _inside(Json e, DateTime? from, DateTime? to) {
    final start = DateTime.parse(e['start'] as String);
    return (from == null || !start.isBefore(from)) &&
        (to == null || start.isBefore(to));
  }

  /// Other calendars take the place of these. Keeps their events until then,
  /// and those that were only shown if they have reminders.
  void handOver(String source, Set<String> calendars) {
    for (final MapEntry(:key, value: entry) in _reminders.entries) {
      final copy = (entry['event'] as Map?)?.cast<String, dynamic>();
      if (copy == null ||
          !key.startsWith('$source/') ||
          !calendars.contains(copy['calendar'])) {
        continue;
      }
      _events.putIfAbsent(key, () => {...copy, 'source': source});
      entry.remove('event');
    }
    _keep(source, (e) => calendars.contains(e['calendar']));
  }

  /// The calendar is disconnected. Its events now belong to the app.
  void keep(String source) => _keep(source, (_) => true);

  void _keep(String source, bool Function(Json e) test) {
    for (final e in _of(source).toList()) {
      if (!test(e.value)) continue;
      if (e.value['deleted'] == true) {
        _events.remove(e.key);
      } else {
        // Edits that were not sent yet go out if it is connected again.
        e.value['kept'] = true;
      }
    }
    _changed();
  }

  void clear() {
    if (_events.isEmpty && _reminders.isEmpty) return;
    _events.clear();
    _reminders.clear();
    _changed();
  }

  /// Removes kept events of calendars that are read another way now. What was
  /// changed here stays. Returns the keys that are gone.
  Set<String> eraseKept(String source, Set<String> calendars) {
    final keys = {
      for (final e in _of(source))
        if (e.value['kept'] == true &&
            e.value['own'] != true &&
            e.value['changed'] == null &&
            calendars.contains(e.value['calendar']))
          e.key,
    };
    if (keys.isEmpty) return keys;
    keys.forEach(_events.remove);
    _changed();
    return keys;
  }

  /// Removes events from the app only. Those no calendar has are left, and so
  /// are reminders, unless [own] is set. Returns the keys that are gone.
  Set<String> erase(String source, {String? calendar, bool own = false}) {
    final keys = {
      for (final e in _of(source))
        if ((calendar == null || e.value['calendar'] == calendar) &&
            (own || e.value['own'] != true))
          e.key,
    };
    keys.forEach(_events.remove);
    if (own) _reminders.removeWhere((key, _) => key.startsWith('$source/'));
    _changed();
    return keys;
  }
}
