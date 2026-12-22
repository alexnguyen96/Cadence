import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../data/store.dart';
import '../services/secrets.dart';
import 'calendar_bridge.dart';
import 'google_calendar.dart';

/// Connected calendars: events to show next to tasks, and the mirrors that
/// copy tasks into a calendar of their own.
class CalendarHub extends ChangeNotifier {
  CalendarHub(this.store, this.secrets, {this.apple, this.openAuth});

  final AppStore store;
  final SecretStore secrets;

  /// Null on platforms without EventKit.
  final CalendarBackend? apple;

  /// Opens a sign-in page and returns the redirect it ends on.
  final Future<String> Function(Uri url, String scheme)? openAuth;

  static const calendarName = 'Cadence';

  final _backends = <String, CalendarBackend>{};
  final _calendars = <String, List<CalendarInfo>>{};
  final _errors = <String, String>{};
  Map<DateTime, List<CalendarEvent>> _events = {};
  DateTime? _from;
  DateTime? _to;
  bool _busy = false;
  Future<void>? _loading;

  bool get isBusy => _busy;
  bool isConnected(String id) => _backends.containsKey(id);
  List<CalendarInfo> calendarsOf(String id) => _calendars[id] ?? const [];
  String? errorOf(String id) => _errors[id];
  DateTime? lastRun(String id) =>
      DateTime.tryParse(store.setting<String>('calendar_run_$id') ?? '');

  Future<void> start() async {
    if (apple != null && store.setting<bool>('calendar_apple') == true) {
      _backends['apple'] = apple!;
    }
    final client = await secrets.read(Secret.googleClient);
    final refresh = await secrets.read(Secret.googleRefresh);
    if (client != null && refresh != null) {
      _backends['google'] = GoogleCalendar(
        clientId: client,
        refreshToken: refresh,
      );
    }
    for (final id in _backends.keys.toList()) {
      await _loadCalendars(id);
    }
    notifyListeners();
  }

  Future<void> connectApple() async {
    _backends['apple'] = apple!;
    await _loadCalendars('apple', rethrowErrors: true);
    store.setSetting('calendar_apple', true);
    _showAllByDefault('apple');
    await reload();
  }

  Future<void> connectGoogle(String clientId) async {
    if (!GoogleAuth.isValidClientId(clientId)) {
      throw const IntegrationException(
        'That is not a Google iOS client ID. It ends in '
        '.apps.googleusercontent.com.',
      );
    }
    final auth = GoogleAuth(clientId);
    final callback = await openAuth!(auth.authorizeUrl, auth.scheme);
    final refresh = await auth.finish(callback);
    await secrets.write(Secret.googleClient, clientId);
    await secrets.write(Secret.googleRefresh, refresh);
    _backends['google'] = GoogleCalendar(
      clientId: clientId,
      refreshToken: refresh,
    );
    await _loadCalendars('google', rethrowErrors: true);
    _showAllByDefault('google');
    await reload();
  }

  Future<void> disconnect(String id) async {
    final backend = _backends.remove(id);
    if (backend != null) CalendarBridge(store, backend).disconnect();
    _calendars.remove(id);
    _errors.remove(id);
    if (id == 'google') {
      await secrets.write(Secret.googleRefresh, null);
    } else {
      store.setSetting('calendar_apple', false);
    }
    store.setSetting('calendars_$id', null);
    await reload();
  }

  Future<void> _loadCalendars(String id, {bool rethrowErrors = false}) async {
    try {
      _calendars[id] = await _backends[id]!.calendars();
      _errors.remove(id);
    } catch (e) {
      _errors[id] = describe(e);
      if (rethrowErrors) {
        _backends.remove(id);
        throw IntegrationException(describe(e));
      }
    }
  }

  static String describe(Object e) => switch (e) {
    IntegrationException() => e.message,
    FormatException() => e.message,
    _ when '$e'.contains('Permission') =>
      'Calendar access is off. Turn it on in iOS Settings, then Cadence.',
    _ when '$e'.contains('CANCELED') => 'Sign-in was cancelled',
    _ when '$e'.contains('SocketException') || '$e'.contains('Timeout') =>
      'No connection',
    _ => '$e',
  };

  // --------------------------------------------------------------- overlay

  Set<String> shownIn(String id) => {
    ...?(store.setting<List>('calendars_$id'))?.cast<String>(),
  };

  void _showAllByDefault(String id) {
    if (store.setting<List>('calendars_$id') != null) return;
    store.setSetting('calendars_$id', [for (final c in calendarsOf(id)) c.id]);
  }

  Future<void> setShown(String id, String calendar, bool shown) {
    final next = shownIn(id);
    shown ? next.add(calendar) : next.remove(calendar);
    store.setSetting('calendars_$id', next.toList());
    return reload();
  }

  List<CalendarEvent> eventsOn(DateTime day) =>
      _events[dateOnly(day)] ?? const [];

  /// Loads events for a visible range, with a margin so paging feels instant.
  void ensure(DateTime from, DateTime to) {
    if (_backends.isEmpty) return;
    if (_from != null && !from.isBefore(_from!) && !to.isAfter(_to!)) return;
    _from = addDays(dateOnly(from), -31);
    _to = addDays(dateOnly(to), 62);
    reload();
  }

  Future<void> reload() async {
    // A second request waits for the first and then reads the newest range.
    while (_loading != null) {
      await _loading;
    }
    final run = _reload();
    _loading = run;
    await run;
    _loading = null;
  }

  Future<void> _reload() async {
    final from = _from ?? addDays(store.today, -31);
    final to = _to ?? addDays(store.today, 62);
    final next = <DateTime, List<CalendarEvent>>{};
    for (final e in _backends.entries.toList()) {
      final mirror = CalendarBridge(store, e.value).targetCalendar;
      // Mirrored tasks are already on screen as tasks.
      final ids = shownIn(e.key).where((c) => c != mirror);
      if (ids.isEmpty) continue;
      try {
        for (final event in await e.value.events(from, to, ids)) {
          var day = dateOnly(event.start);
          // An event ending at midnight does not touch the next day.
          final last = event.allDay
              ? dateOnly(event.end)
              : dateOnly(event.end.subtract(const Duration(seconds: 1)));
          for (var i = 0; i < 366 && (i == 0 || !day.isAfter(last)); i++) {
            (next[day] ??= []).add(event);
            day = addDays(day, 1);
          }
        }
        _errors.remove(e.key);
      } catch (error) {
        _errors[e.key] = describe(error);
      }
    }
    for (final list in next.values) {
      list.sort(
        (a, b) => a.allDay != b.allDay
            ? (a.allDay ? -1 : 1)
            : a.start.compareTo(b.start),
      );
    }
    _events = next;
    notifyListeners();
  }

  // ---------------------------------------------------------------- mirror

  bool mirrors(String id) =>
      _backends[id] != null &&
      CalendarBridge(store, _backends[id]!).targetCalendar != null;

  Future<void> setMirror(String id, bool on) async {
    final backend = _backends[id]!;
    final bridge = CalendarBridge(store, backend);
    if (!on) {
      bridge.disconnect();
      notifyListeners();
      return;
    }
    final existing = calendarsOf(id)
        .where((c) => c.name == calendarName && c.writable)
        .firstOrNull;
    bridge.targetCalendar =
        existing?.id ?? await backend.createCalendar(calendarName);
    await _loadCalendars(id);
    await sync();
  }

  /// Runs every active mirror once.
  Future<void> sync() async {
    if (_busy) return;
    _busy = true;
    notifyListeners();
    try {
      for (final e in _backends.entries.toList()) {
        if (!mirrors(e.key)) continue;
        try {
          await CalendarBridge(store, e.value).run();
          _errors.remove(e.key);
          store.setSetting(
            'calendar_run_${e.key}',
            DateTime.now().toIso8601String(),
          );
        } catch (error) {
          _errors[e.key] = describe(error);
        }
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
