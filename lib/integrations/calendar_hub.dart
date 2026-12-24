import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../data/store.dart';
import '../services/secrets.dart';
import 'device_calendar.dart';
import 'calendar_bridge.dart';
import 'dav_client.dart';
import 'event_store.dart';
import 'google_calendar.dart';
import 'google_tasks.dart';
import 'icloud_calendar.dart';
import 'steady.dart';
import 'task_bridge.dart';

/// Connected calendars.
///
/// Events of a calendar are either only shown next to tasks, or brought into
/// the app, where they can be edited and stay after disconnecting. Tasks can be
/// copied into a calendar of their own.
class CalendarHub extends ChangeNotifier {
  CalendarHub(
    this.store,
    this.secrets, {
    required this.events,
    this.device,
    this.openAuth,
    this.client,
  }) {
    events
      ..staysHere = oneWay
      ..addListener(notifyListeners);
  }

  final AppStore store;
  final SecretStore secrets;
  final EventStore events;

  /// Null on platforms without a system calendar.
  final CalendarBackend? device;

  /// Opens a sign-in page and returns the redirect it ends on.
  final Future<String> Function(Uri url, String scheme)? openAuth;

  /// Replaces the network in tests.
  final http.Client? client;

  /// Told which events are under another key now, or gone with a connection
  /// that was replaced. The calendar still has them.
  void Function(Set<String> keys)? onReplaced;

  static const calendarName = 'Cadence';

  final _backends = <String, CalendarBackend>{};
  final _calendars = <String, List<CalendarInfo>>{};
  final _errors = <String, String>{};
  GoogleTasks? _googleTasks;
  Map<DateTime, List<CalendarEvent>> _live = {};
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

  /// The Google account the phone signs in to, when that way was chosen.
  String? get systemGoogle => store.setting<String>('google_account');

  Future<void> start() async {
    if (await secrets.read(Secret.icloud) case final saved?) {
      _useICloud(CalDavAccount.decode(saved));
    }
    if (device != null && store.setting<bool>('calendar_apple') == true) {
      _backends['apple'] = device!;
    }
    final client = await secrets.read(Secret.googleClient);
    final refresh = await secrets.read(Secret.googleRefresh);
    if (client != null && refresh != null) {
      _useGoogle(client, refresh);
    } else if (systemGoogle case final account? when device != null) {
      _backends['google'] = DeviceCalendar(id: 'google', account: account);
    }
    for (final id in _backends.keys.toList()) {
      await _loadCalendars(id);
    }
    notifyListeners();
  }

  void _useGoogle(String clientId, String refresh) {
    final session = GoogleSession(
      clientId: clientId,
      refreshToken: refresh,
      client: client,
    );
    _backends['google'] = GoogleCalendar(session);
    _googleTasks = GoogleTasks(session);
  }

  Future<void> connectDevice() async {
    _backends['apple'] = device!;
    await _loadCalendars('apple', rethrowErrors: true);
    store.setSetting('calendar_apple', true);
    _showAllByDefault('apple');
    await reload();
  }

  void _useICloud(CalDavAccount account) =>
      _backends['icloud'] = ICloudCalendar(account, client: client);

  /// Signs in to iCloud itself. [password] is one the user made for this app.
  /// The first [sync] brings in the events.
  Future<void> connectICloud(String email, String password) async {
    final account = ICloudCalendar.account(email, password);
    if (account.user.isEmpty || account.password.isEmpty) {
      throw const IntegrationException('Enter your email and the password');
    }
    _useICloud(account);
    await _loadCalendars('icloud', rethrowErrors: true);
    await secrets.write(Secret.icloud, account.encode());
    store.setSetting('import_icloud', true);
    if (isConnected('apple')) {
      await _takeOverDevice();
    } else {
      _showAllByDefault('icloud');
    }
    await reload();
  }

  /// Calendars of the device that Cadence reads from iCloud itself.
  Set<String> _doubled = const {};

  /// The iPhone's own connection has iCloud's calendars too. They must not
  /// show up a second time, so everything about them goes to the new one.
  Future<void> _takeOverDevice() async {
    final before = calendarsOf('apple');
    final shown = shownIn('apple');
    await _loadCalendars('apple');
    final hidden = {
      for (final c in before)
        if (_doubled.contains(c.id) && !shown.contains(c.id)) c.name,
    };
    if (store.setting<List>('calendars_icloud') == null) {
      store.setSetting('calendars_icloud', [
        for (final c in calendarsOf('icloud'))
          if (c.name != calendarName && !hidden.contains(c.name)) c.id,
      ]);
    }
    if (oneWay('apple')) store.setSetting('one_way_icloud', true);
    final chosen = store.setting<String>('event_home');
    for (final c in before) {
      if (chosen != 'apple/${c.id}' || !_doubled.contains(c.id)) continue;
      final same = calendarsOf('icloud').firstWhere((i) => i.name == c.name);
      store.setSetting('event_home', 'icloud/${same.id}');
    }
    events.handOver('apple', _doubled);
    for (final id in _doubled) {
      _setCursor('apple', id, null);
    }
    final device = CalendarBridge(store, _backends['apple']!);
    if (_doubled.contains(device.targetCalendar)) {
      final tasks = calendarsOf('icloud')
          .where((c) => c.name == calendarName && c.writable)
          .firstOrNull;
      if (tasks != null) {
        // Every entry names its task, so none is made twice.
        device.disconnect();
        CalendarBridge(store, _backends['icloud']!).targetCalendar = tasks.id;
      }
    }
  }

  /// The client ID to sign in with: the one the user entered, or the app's own.
  Future<String?> googleClient() async {
    final saved = await secrets.read(Secret.googleClient);
    if (saved != null) return saved;
    return GoogleAuth.isValidClientId(builtInGoogleClient)
        ? builtInGoogleClient
        : null;
  }

  Future<void> connectGoogle(String clientId) async {
    if (!GoogleAuth.isValidClientId(clientId)) {
      throw const IntegrationException(
        'That is not a Google iOS client ID. It ends in '
        '.apps.googleusercontent.com.',
      );
    }
    final auth = GoogleAuth(clientId, client: client);
    final callback = await openAuth!(auth.authorizeUrl, auth.scheme);
    final refresh = await auth.finish(callback);
    await secrets.write(Secret.googleClient, clientId);
    await secrets.write(Secret.googleRefresh, refresh);
    store.setSetting('google_account', null);
    _useGoogle(clientId, refresh);
    await _finishGoogle();
  }

  /// Uses a Google account that is signed in under the phone's Settings.
  Future<void> connectSystemGoogle(String account) async {
    _backends['google'] = DeviceCalendar(id: 'google', account: account);
    store.setSetting('google_account', account);
    await _finishGoogle();
    // Its calendars must not show up a second time.
    if (isConnected('apple')) await _loadCalendars('apple');
    await reload();
  }

  Future<void> _finishGoogle() async {
    await _loadCalendars('google', rethrowErrors: true);
    _showAllByDefault('google');
    store.setSetting('import_google', true);
    await setMirror('google', true);
    await reload();
  }

  /// Ends the connection. Events and tasks that came from it stay in the app.
  Future<void> disconnect(String id) async {
    final backend = _backends.remove(id);
    if (backend != null) CalendarBridge(store, backend).disconnect();
    _calendars.remove(id);
    _errors.remove(id);
    events
      ..keep(id)
      ..follow(id);
    store.saveModule('import_$id', <String, dynamic>{});
    switch (id) {
      case 'google':
        final session = _googleTasks?.session;
        _googleTasks = null;
        store.setSetting('google_account', null);
        await secrets.write(Secret.googleRefresh, null);
        await session?.revoke();
      case 'icloud':
        store.setSetting('icloud_names', null);
        await secrets.write(Secret.icloud, null);
        // The device's own connection has these calendars again.
        if (isConnected('apple')) await _loadCalendars('apple');
      default:
        store.setSetting('calendar_apple', false);
    }
    store.setSetting('calendars_$id', null);
    await reload();
  }

  Future<void> _loadCalendars(String id, {bool rethrowErrors = false}) async {
    try {
      final found = [...await _backends[id]!.calendars()];
      if (id == 'icloud') {
        final names = [for (final c in found) c.name];
        if (!listEquals(store.setting<List>('icloud_names'), names)) {
          store.setSetting('icloud_names', names);
        }
      } else if (id == 'apple') {
        // Kept, because iCloud may be out of reach when the app starts. Not
        // every calendar the device calls iCloud is there: those the user only
        // subscribed to are not.
        final names = store.setting<List>('icloud_names') ?? const [];
        _doubled = {
          for (final c in found)
            if (c.account == 'iCloud' && names.contains(c.name)) c.id,
        };
        found.removeWhere(
          (c) => c.account == systemGoogle || _doubled.contains(c.id),
        );
      }
      _calendars[id] = found;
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
      'Calendar access is off. Turn it on in the system settings for Cadence.',
    _ when '$e'.contains('CANCELED') => 'Sign-in was cancelled',
    _ when connectionLost(e) => 'No connection',
    _ => '$e',
  };

  // --------------------------------------------------------------- showing

  Set<String> shownIn(String id) => {
    ...?(store.setting<List>('calendars_$id'))?.cast<String>(),
  };

  void _showAllByDefault(String id) {
    if (store.setting<List>('calendars_$id') != null) return;
    store.setSetting('calendars_$id', [
      for (final c in calendarsOf(id))
        if (c.name != calendarName) c.id,
    ]);
  }

  Future<void> setShown(String id, String calendar, bool shown) async {
    final next = shownIn(id);
    shown ? next.add(calendar) : next.remove(calendar);
    store.setSetting('calendars_$id', next.toList());
    if (imports(id)) {
      if (shown) {
        await sync();
      } else {
        events.erase(id, calendar: calendar);
        _setCursor(id, calendar, null);
      }
    }
    await reload();
  }

  List<CalendarEvent> eventsOn(DateTime day) {
    final live = _live[dateOnly(day)];
    final kept = events.on(day);
    if (live == null) return kept.length < 2 ? kept : _sorted(kept);
    return _sorted([...live, ...kept]);
  }

  static List<CalendarEvent> _sorted(List<CalendarEvent> list) => [...list]
    ..sort(
      (a, b) => a.allDay != b.allDay
          ? (a.allDay ? -1 : 1)
          : a.start.compareTo(b.start),
    );

  /// What the reminders of an event are kept under, also when it is only shown.
  /// Null while its calendar is not known.
  String? keyOf(CalendarEvent e) {
    if (e.key != null) return e.key;
    for (final MapEntry(key: source, value: list) in _calendars.entries) {
      if (list.any((c) => c.id == e.calendarId)) {
        return EventStore.keyOf(source, e);
      }
    }
    return null;
  }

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
      if (imports(e.key)) continue;
      // Without a connection at the start of the app they are still missing.
      if (!_calendars.containsKey(e.key)) await _loadCalendars(e.key);
      if (!_calendars.containsKey(e.key)) continue;
      final mirror = CalendarBridge(store, e.value).targetCalendar;
      final shown = shownIn(e.key);
      // Mirrored tasks are already on screen as tasks.
      final ids = {
        for (final c in calendarsOf(e.key))
          if (c.id != mirror && shown.contains(c.id)) c.id,
      };
      if (ids.isEmpty) {
        events.follow(e.key);
        continue;
      }
      try {
        final found = await e.value.events(from, to, ids);
        for (final event in found) {
          for (final day in event.days) {
            (next[day] ??= []).add(event);
          }
        }
        if (_backends[e.key] == e.value) {
          events.follow(e.key, found, ids, from, to);
        }
        _errors.remove(e.key);
      } catch (error) {
        _errors[e.key] = describe(error);
      }
    }
    _live = next;
    notifyListeners();
  }

  // ---------------------------------------------------------------- import

  /// Whether events are brought into the app instead of only shown.
  bool imports(String id) =>
      _backends[id] is ImportBackend &&
      (store.setting<bool>('import_$id') ?? id == 'google');

  Future<void> setImport(String id, bool on) async {
    store.setSetting('import_$id', on);
    if (on) {
      await sync();
    } else {
      events.erase(id);
      store.saveModule('import_$id', <String, dynamic>{});
    }
    await reload();
  }

  /// Whether events only travel from the calendar to the app. Edits and
  /// deletions in the app then leave the calendar as it is.
  bool oneWay(String id) => store.setting<bool>('one_way_$id') == true;

  void setOneWay(String id, bool on) {
    // Also for what was changed a moment ago and is still waiting.
    if (on) events.holdBack(id);
    store.setSetting('one_way_$id', on);
    notifyListeners();
  }

  void _setCursor(String id, String calendar, String? cursor) {
    final module = store.module('import_$id');
    store.saveModule('import_$id', {
      ...module,
      'cursors': {...?(module['cursors'] as Map?), calendar: cursor},
    });
  }

  Future<void> _import(String id, ImportBackend backend) async {
    if (!_calendars.containsKey(id)) {
      await _loadCalendars(id);
      if (errorOf(id) case final error?) throw IntegrationException(error);
    }
    final generation = store.generation;
    bool stopped() =>
        store.generation != generation || _backends[id] != backend;
    final mirror = CalendarBridge(store, backend).targetCalendar;
    IntegrationException? problem;
    for (final calendar in calendarsOf(id)) {
      if (calendar.id == mirror || !shownIn(id).contains(calendar.id)) continue;
      var cursor =
          (store.module('import_$id')['cursors'] as Map?)?[calendar.id]
              as String?;
      for (final w in events.waiting(id, calendar.id)) {
        if (oneWay(id)) break;
        try {
          w.gone
              ? await backend.delete(w.event)
              : await backend.update(w.event, w.draft, only: w.changed);
          events.settled(w.event.key!, sent: w.draft);
        } on EventGone {
          events.settled(w.event.key!, drop: true);
        } on RequestRefused catch (e) {
          // Not allowed to change this one: show it as the calendar has it.
          events.settled(w.event.key!, drop: true);
          cursor = null;
          problem = e;
        }
        if (stopped()) return;
      }
      final pull = await backend.pull(calendar.id, cursor, store.clock());
      if (stopped()) return;
      final replaced = events.merge(id, calendar, pull);
      if (replaced.isNotEmpty) onReplaced?.call(replaced);
      _setCursor(id, calendar.id, pull.cursor);
    }
    if (id == 'icloud') {
      // Everything is here, so what the device had of it is out of date.
      final old = events.eraseKept('apple', _doubled);
      if (old.isNotEmpty) onReplaced?.call(old);
    }
    if (problem != null) throw problem;
  }

  // ------------------------------------------------------------ new events

  /// Connected calendars whose events are only shown.
  List<String> get onlyShown => [
    for (final e in _backends.entries)
      if (e.value is ImportBackend && !imports(e.key)) e.key,
  ];

  /// Calendars a new event can go to, with the service they belong to.
  List<({String source, CalendarInfo calendar})> get homes => [
    for (final e in _backends.entries)
      if (imports(e.key))
        for (final c in calendarsOf(e.key))
          if (c.writable &&
              shownIn(e.key).contains(c.id) &&
              c.id != CalendarBridge(store, e.value).targetCalendar)
            (source: e.key, calendar: c),
  ];

  /// The one new events go to: the chosen one, or the first.
  ({String source, CalendarInfo calendar})? get home {
    final all = homes;
    final chosen = store.setting<String>('event_home');
    return all
            .where((h) => '${h.source}/${h.calendar.id}' == chosen)
            .firstOrNull ??
        all.firstOrNull;
  }

  void setHome(({String source, CalendarInfo calendar}) home) {
    store.setSetting('event_home', '${home.source}/${home.calendar.id}');
    notifyListeners();
  }

  /// Makes an event in the calendar named [name], or else in [home], and
  /// returns the key the app keeps it under. There must be a home. With
  /// one-way sync only the app gets it.
  Future<String> addEvent(EventDraft draft, {String name = ''}) async {
    final wanted = name.trim().toLowerCase();
    final to =
        homes
            .where((h) => h.calendar.name.toLowerCase() == wanted)
            .firstOrNull ??
        home!;
    if (oneWay(to.source)) return events.addOwn(to.source, to.calendar, draft);
    final event = CalendarEvent(
      id: await _backends[to.source]!.create(to.calendar.id, draft),
      calendarId: to.calendar.id,
      title: draft.title,
      start: draft.start,
      end: draft.end,
      allDay: draft.allDay,
      color: to.calendar.color,
      notes: draft.notes,
    );
    events.merge(to.source, to.calendar, (
      events: [event],
      gone: const {},
      isFull: false,
      from: null,
      to: null,
      cursor: null,
    ));
    return EventStore.keyOf(to.source, event);
  }

  // ---------------------------------------------------------------- delete

  /// Everything in the app that came from this connection.
  ({int events, int tasks}) dataOf(String id) => (
    events: events.count(id),
    tasks: id != 'google'
        ? 0
        : TaskBridge.linked(
            store,
            GoogleTasks.module,
          ).where((t) => store.task(t) != null).length,
  );

  /// Deletes that data from the app and leaves the calendar service alone.
  /// Returns the keys of the events, for others that link to them.
  Future<Set<String>> deleteData(String id) async {
    if (isConnected(id)) await disconnect(id);
    if (id == 'google') {
      final tasks = TaskBridge.linked(store, GoogleTasks.module);
      final projects = TaskBridge.projects(store, GoogleTasks.module);
      // First, so nothing that follows can reach Google.
      TaskBridge.disconnect(store, GoogleTasks.module);
      for (final task in tasks) {
        if (store.task(task) != null) store.deleteTask(task);
      }
      for (final project in projects) {
        if (!store.tasks.any((t) => t.projectId == project)) {
          store.deleteProject(project);
        }
      }
    }
    return events.erase(id, own: true);
  }

  // ------------------------------------------------------------------ sync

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
    if (!mirrors(id)) {
      // One may have been made elsewhere since the last look.
      await _loadCalendars(id);
      final existing = calendarsOf(id)
          .where((c) => c.name == calendarName && c.writable)
          .firstOrNull;
      bridge.targetCalendar =
          existing?.id ?? await backend.createCalendar(calendarName);
      await _loadCalendars(id);
    }
    await sync();
  }

  /// Runs everything that is switched on once.
  Future<void> sync() async {
    if (_busy || store.mode == 'signed_out') return;
    _busy = true;
    notifyListeners();
    try {
      for (final e in _backends.entries.toList()) {
        final backend = e.value;
        try {
          if (imports(e.key)) await _import(e.key, backend as ImportBackend);
          if (mirrors(e.key)) await CalendarBridge(store, backend).run();
          if (e.key == 'google') await _syncGoogleTasks();
          _errors.remove(e.key);
          store.setSetting(
            'calendar_run_${e.key}',
            DateTime.now().toIso8601String(),
          );
        } on SyncStopped {
          return;
        } catch (error) {
          _errors[e.key] = describe(error);
        }
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Google Tasks is a separate permission, so the calendar works without it.
  String? tasksNote;

  Future<void> _syncGoogleTasks() async {
    final backend = _googleTasks;
    if (backend == null || !imports('google')) return;
    try {
      await TaskBridge(store, backend).run();
      tasksNote = null;
    } on RequestRefused catch (e) {
      if (e.status != 403) rethrow;
      tasksNote = e.message.contains('scope')
          ? 'Tasks from Google are not included yet. Disconnect and sign in '
                'again to allow it.'
          : 'Tasks from Google are not included: ${e.message}';
    }
  }

  @override
  void dispose() {
    events.removeListener(notifyListeners);
    super.dispose();
  }
}
