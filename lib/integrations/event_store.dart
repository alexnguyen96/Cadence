import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../data/storage_base.dart';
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

  final _events = <String, Json>{};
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
    return storage.write(_file, jsonEncode({'version': 1, 'events': _events}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // --------------------------------------------------------------- reading

  static String keyOf(String source, CalendarEvent e) =>
      '$source/${e.calendarId}/${e.id}';

  CalendarEvent _view(String key, Json e) => CalendarEvent(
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

  int count(String source) => _of(source).length;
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
    _changed();
  }

  void remove(String key) {
    final e = _events[key];
    if (e == null) return;
    if (e['kept'] == true) {
      _events.remove(key);
    } else {
      e['deleted'] = true;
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
    } else if (sent == null || sent == _view(key, e).draft) {
      e.remove('changed');
    }
    _changed();
  }

  /// Takes over what a calendar reported.
  void merge(String source, CalendarInfo calendar, EventPull pull) {
    final seen = <String>{};
    // The same account can come back under other ids, through iOS or directly.
    String look(Json e) => '${e['title']}|${e['start']}|${e['end']}';
    final kept = {
      for (final e in _of(source))
        if (e.value['kept'] == true && e.value['changed'] == null)
          look(e.value): e.key,
    };
    for (final event in pull.events) {
      final key = keyOf(source, event);
      seen.add(key);
      final old = _events[key];
      final info = {
        'calendar_name': calendar.name,
        'color': event.color,
        'writable': calendar.writable && event.writable,
      };
      // An edit made here goes out first; the answer then settles it.
      if (old != null && (old['changed'] != null || old['deleted'] == true)) {
        old
          ..addAll(info)
          ..remove('kept');
        continue;
      }
      final next = _events[key] = {
        'id': event.id,
        'source': source,
        'calendar': calendar.id,
        ...info,
        'title': event.title,
        'notes': event.notes,
        if (event.place.isNotEmpty) 'place': event.place,
        'repeating': event.isRepeating,
        ..._times(event.start, event.end, event.allDay),
      };
      final twin = kept[look(next)];
      if (twin != null && twin != key) _events.remove(twin);
    }
    final gone = {
      for (final e in _of(source))
        if (e.value['calendar'] == calendar.id &&
            !seen.contains(e.key) &&
            e.value['kept'] != true &&
            (pull.gone.contains(e.value['id']) ||
                (pull.isFull && _inside(e.value, pull.from, pull.to))))
          e.key,
    };
    if (seen.isEmpty && gone.isEmpty) return;
    gone.forEach(_events.remove);
    _changed();
  }

  static bool _inside(Json e, DateTime? from, DateTime? to) {
    final start = DateTime.parse(e['start'] as String);
    return (from == null || !start.isBefore(from)) &&
        (to == null || start.isBefore(to));
  }

  /// The calendar is disconnected. Its events now belong to the app.
  void keep(String source) {
    for (final e in _of(source).toList()) {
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
    if (_events.isEmpty) return;
    _events.clear();
    _changed();
  }

  /// Removes events from the app only. Returns the keys that are gone.
  Set<String> erase(String source, {String? calendar}) {
    final keys = {
      for (final e in _of(source))
        if (calendar == null || e.value['calendar'] == calendar) e.key,
    };
    keys.forEach(_events.remove);
    _changed();
    return keys;
  }
}
