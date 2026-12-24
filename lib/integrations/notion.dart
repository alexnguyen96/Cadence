import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/vault.dart';
import '../data/store.dart';
import 'calendar_bridge.dart' show CalendarEvent, EventDraft;
import 'event_store.dart';
import 'integration_exception.dart';
import 'steady.dart';

class NotionSource {
  const NotionSource(this.id, this.name);
  final String id;
  final String name;
}

/// Notion had trouble with a request and may have carried it out or not.
class _Unsure extends IntegrationException {
  const _Unsure(super.message);
}

class NotionApi {
  NotionApi(this._token, {http.Client? client, this.pause = _defaultPause})
    : _client = client ?? http.Client();

  /// Notion allows about three requests per second.
  static const _defaultPause = Duration(milliseconds: 340);
  final Duration pause;
  final String _token;
  final http.Client _client;

  final _clock = Stopwatch()..start();
  Duration _next = Duration.zero;

  /// Waits until the next request may start. Several can be under way.
  Future<void> _turn() {
    final now = _clock.elapsed;
    final at = _next > now ? _next : now;
    _next = at + pause;
    return Future<void>.delayed(at - now);
  }

  /// About one second, then two, then four.
  Future<void> _rest(int attempt) =>
      Future<void>.delayed(pause * (3 << attempt));

  static bool _isPassing(Object e) => e is _Unsure || connectionLost(e);

  /// Tries again when the connection breaks, unless [once] is set.
  Future<Json> call(
    String method,
    String path, [
    Json? body,
    bool once = false,
  ]) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _ask(method, path, body);
      } catch (e) {
        if (once || attempt >= 3 || !_isPassing(e)) rethrow;
        if (e is TimeoutException) attempt++;
        await _rest(attempt);
      }
    }
  }

  Future<Json> _ask(String method, String path, Json? body) async {
    for (var attempt = 0; ; attempt++) {
      await _turn();
      final request =
          http.Request(method, Uri.https('api.notion.com', '/v1/$path'))
            ..headers.addAll({
              'Authorization': 'Bearer $_token',
              'Notion-Version': '2025-09-03',
              'Content-Type': 'application/json',
            });
      if (body != null) request.body = jsonEncode(body);
      final response = await answerTo(_client, request);
      final status = response.statusCode;
      if (status == 429 && attempt < 4) {
        final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 2;
        final then = _clock.elapsed + pause * (3 * wait);
        if (then > _next) _next = then;
        continue;
      }
      Json data = const {};
      try {
        data = (jsonDecode(utf8.decode(response.bodyBytes)) as Map).cast();
      } catch (_) {
        // A page from a server in between instead of an answer from Notion.
        if (status < 300) throw const _Unsure('Notion gave no proper answer');
      }
      if (status < 300) return data;
      final message = switch (status) {
        401 => 'Notion does not accept this token',
        404 =>
          'Notion can’t find that database. Share it with your integration.',
        _ => 'Notion: ${data['message'] ?? status}',
      };
      // 409: something else was written at the same moment.
      if (status == 409 || status == 429 || status >= 500) {
        throw _Unsure(message);
      }
      throw status == 401
          ? IntegrationException(message)
          : RequestRefused(message, status);
    }
  }

  /// Adds a row and returns its id. When the connection breaks, Notion may
  /// have the row already, so it is looked up by [mark] before trying again.
  Future<String> create(String source, String mark, Json properties) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final page = await call('POST', 'pages', {
          'parent': {'type': 'data_source_id', 'data_source_id': source},
          'properties': properties,
        }, true);
        return page['id'] as String;
      } catch (e) {
        if (attempt >= 3 || !_isPassing(e)) rethrow;
      }
      await _rest(attempt);
      final found = await call('POST', 'data_sources/$source/query', {
        'page_size': 1,
        'filter': {
          'property': 'Todoist ID',
          'rich_text': {'equals': mark},
        },
      });
      final pages = found['results'] as List;
      if (pages.isNotEmpty) return (pages.first as Map)['id'] as String;
    }
  }

  Future<List<NotionSource>> sources() async {
    final data = await call('POST', 'search', {
      'filter': {'property': 'object', 'value': 'data_source'},
      'page_size': 100,
    });
    return [
      for (final raw in data['results'] as List)
        NotionSource(
          (raw as Map)['id'] as String,
          _plain(raw['title']).isEmpty ? 'Untitled' : _plain(raw['title']),
        ),
    ];
  }

  static String _plain(Object? rich) => rich is! List
      ? ''
      : rich.map((r) => (r as Map)['plain_text'] ?? '').join();
}

/// A row in the database: a task, or an event brought in from a calendar.
class _Row {
  const _Row({
    required this.title,
    required this.locked,
    this.start,
    this.end,
    this.timed = false,
    this.priority,
    this.labels = const [],
    required this.project,
  });

  _Row.task(Task t, String project, {required bool locked})
    : this(
        title: t.title,
        locked: locked,
        start: t.due?.date,
        end: t.due?.hasTime == true && t.durationMinutes != null ? t.end : null,
        timed: t.due?.hasTime ?? false,
        priority: t.priority,
        labels: t.labels,
        project: project,
      );

  _Row.event(CalendarEvent e, String calendar, {required bool locked})
    : this(
        title: e.title,
        locked: locked,
        start: e.start,
        end: e.end.isAfter(e.start) ? e.end : null,
        timed: !e.allDay,
        project: calendar,
      );

  final String title;

  /// Whether the text is encrypted with the user's key.
  final bool locked;
  final DateTime? start;

  /// Inclusive for whole days, like Notion shows it.
  final DateTime? end;
  final bool timed;

  /// Null for events, which have neither priority nor labels.
  final int? priority;
  final List<String> labels;
  final String project;

  int? get minutes => timed && start != null && end != null
      ? end!.difference(start!).inMinutes
      : null;

  String? _iso(DateTime? d) => d == null
      ? null
      : timed
      ? isoDateTime(d)
      : isoDate(d);

  /// As an event, of an hour unless it says otherwise. It must have a start.
  EventDraft draft({
    String? title,
    Duration length = const Duration(hours: 1),
    String notes = '',
  }) => (
    title: title ?? this.title,
    start: start!,
    end: end ?? (timed ? start!.add(length) : start!),
    allDay: !timed,
    notes: notes,
  );

  /// What both sides are compared by. Labels are not written when locked, so
  /// they are not compared either.
  String get print => jsonEncode([
    title,
    _iso(start),
    if (priority != null) ...[
      priority,
      locked ? const <String>[] : ([...labels]..sort()),
    ] else
      _iso(end),
    if (locked) 'locked',
  ]);
}

/// Two-way sync between the app and one Notion database.
class NotionBridge {
  NotionBridge(this.store, this.api, {this.events, this.addEvent});

  final AppStore store;
  final NotionApi api;

  /// Events brought in from calendars. They get rows of their own, unless the
  /// user switched that off.
  final EventStore? events;

  /// Makes an event for a row typed in Notion, in the calendar of that name if
  /// there is one, and returns its key. Null without a calendar to put it in.
  final Future<String> Function(EventDraft draft, String calendar)? addEvent;

  bool _stopped = false;

  /// Ends a run at its next request. Its links are not saved.
  void stop() => _stopped = true;

  static bool syncsEvents(AppStore store) =>
      store.setting<bool>('notion_events') ?? true;

  /// Rows that exist stay in Notion when this is switched off.
  static void setSyncsEvents(AppStore store, bool on) {
    store.setSetting('notion_events', on);
    // Read everything once, to find rows from an earlier time.
    if (on) _readAll(store);
  }

  static void _readAll(AppStore store) {
    final state = store.module('notion');
    if (state['source'] == null) return;
    store.saveModule('notion', {...state, 'full': null});
  }

  static const _properties = {
    'Due': {'date': <String, dynamic>{}},
    'Priority': {
      'select': {
        'options': [
          {'name': 'P1', 'color': 'red'},
          {'name': 'P2', 'color': 'orange'},
          {'name': 'P3', 'color': 'blue'},
          {'name': 'P4', 'color': 'gray'},
        ],
      },
    },
    'Done': {'checkbox': <String, dynamic>{}},
    'Project': {'rich_text': <String, dynamic>{}},
    'Labels': {'multi_select': <String, dynamic>{}},
    'Kind': {
      'select': {
        'options': [
          {'name': 'Task', 'color': 'default'},
          {'name': 'Event', 'color': 'purple'},
        ],
      },
    },
    'Todoist ID': {'rich_text': <String, dynamic>{}},
  };

  static const _eventMark = 'event:';

  /// How far ahead occurrences of repeating events get rows.
  static const _repeatsBack = 30;
  static const _repeatsAhead = 60;

  Json get _state => store.module('notion');
  String? get source => _state['source'] as String?;
  bool get _locks =>
      store.vault != null && store.setting<bool>('lock_notion') == true;

  /// Adds the columns Cadence needs and leaves every other column alone.
  Future<void> connect(NotionSource choice) async {
    final title = await _prepare(choice.id);
    store.saveModule('notion', {
      'source': choice.id,
      'name': choice.name,
      'title': title,
      'columns': _properties.length,
      'links': <String, dynamic>{},
      'events': <String, dynamic>{},
    });
  }

  /// Returns the name of the title column.
  Future<String> _prepare(String id) async {
    final data = await api.call('GET', 'data_sources/$id');
    final existing = (data['properties'] as Map).cast<String, dynamic>();
    final title = existing.entries
        .firstWhere((e) => (e.value as Map)['type'] == 'title')
        .key;
    final missing = <String, dynamic>{};
    for (final e in _properties.entries) {
      final current = existing[e.key] as Map?;
      if (current == null) {
        missing[e.key] = e.value;
      } else if (current['type'] != e.value.keys.first) {
        throw IntegrationException(
          'The "${e.key}" column must be of type ${e.value.keys.first}',
        );
      }
    }
    if (missing.isNotEmpty) {
      await api.call('PATCH', 'data_sources/$id', {'properties': missing});
    }
    return title;
  }

  void disconnect() => store.saveModule('notion', <String, dynamic>{});

  /// Events deleted from the app on purpose keep their rows in Notion.
  static void forgetEvents(AppStore store, Set<String> keys) {
    final state = store.module('notion');
    final links = state['events'];
    if (links is! Map) return;
    store.saveModule('notion', {
      ...state,
      // The same events may come back, and then belong to these rows again.
      'orphans': true,
      'events': {
        for (final e in links.entries)
          if (!keys.contains(e.key)) e.key: e.value,
      },
    });
  }

  String _text(String value, String field) {
    if (value.isEmpty) return value;
    if (_locks) return store.vault!.seal(value, 'notion.$field');
    // Notion takes 2000 characters per piece of text.
    return value.length > 1900 ? value.substring(0, 1900) : value;
  }

  Json _toNotion(_Row row, String titleKey, String mark, {bool? done}) {
    List<Json> rich(String value) => [
      // A locked text is longer, so it may need several pieces.
      for (var i = 0; i < value.length; i += 1900)
        {
          'text': {
            'content': value.substring(
              i,
              i + 1900 > value.length ? value.length : i + 1900,
            ),
          },
        },
    ];
    String at(DateTime d) =>
        row.timed ? d.toUtc().toIso8601String() : isoDate(d);
    return {
      titleKey: {'title': rich(_text(row.title, 'title'))},
      'Due': {
        'date': row.start == null
            ? null
            : {
                'start': at(row.start!),
                if (row.end != null) 'end': at(row.end!),
              },
      },
      if (row.priority != null) ...{
        'Priority': {
          'select': {'name': 'P${row.priority}'},
        },
        'Labels': {
          'multi_select': [
            if (!_locks)
              for (final l in row.labels) {'name': l.replaceAll(',', ' ')},
          ],
        },
      },
      'Done': {'checkbox': ?done},
      'Project': {'rich_text': rich(_text(row.project, 'project'))},
      'Kind': {
        'select': {'name': row.priority == null ? 'Event' : 'Task'},
      },
      'Todoist ID': {'rich_text': rich(mark)},
    }..removeWhere((_, v) => v is Map && v.isEmpty);
  }

  /// Runs one pass. [onProgress] reports finished and total new pages.
  Future<({int sent, int received})> run({
    void Function(int done, int total)? onProgress,
  }) async {
    final id = source;
    if (id == null || store.shutCount > 0) return (sent: 0, received: 0);
    final generation = store.generation;
    void check() {
      if (_stopped || store.generation != generation) {
        throw const SyncStopped();
      }
    }

    var titleKey = _state['title'] as String;
    if (_state['columns'] != _properties.length) {
      // A column was added to the app after this database was connected.
      titleKey = await _prepare(id);
      check();
    }

    Map<String, Json> read(String key, String Function(String) resolve) => {
      for (final e in ((_state[key] as Map?) ?? const {}).entries)
        resolve('${e.key}'): {...(e.value as Map).cast<String, dynamic>()},
    };
    final links = read('links', store.resolve);
    final eventLinks = read('events', (k) => k);
    void remap(String from, String to) {
      final link = links.remove(from);
      if (link != null) links[to] = link;
    }

    final locked = _locks;
    final withEvents = syncsEvents(store);
    final eventRows = withEvents ? events : null;
    // Switching it off also ends the adding of rows that is under way.
    bool wantsEvents() => eventRows != null && syncsEvents(store);

    /// The events that should have a row and have none.
    List<CalendarEvent> rowless() {
      final from = addDays(store.today, -_repeatsBack);
      final until = addDays(store.today, _repeatsAhead);
      return [
        for (final e in eventRows?.all ?? const <CalendarEvent>[])
          if (!eventLinks.containsKey(e.key) &&
              (!e.isRepeating ||
                  !e.start.isBefore(from) && e.start.isBefore(until)))
            e,
      ];
    }

    // Reading a large database takes long, so most runs only ask for what
    // changed. Once a day everything is read, which shows removed rows.
    final now = DateTime.now();
    final lastFull = DateTime.tryParse('${_state['full']}');
    final lastRun = DateTime.tryParse('${_state['read']}');
    final isFull =
        lastRun == null ||
        lastFull == null ||
        now.difference(lastFull).inHours >= 24 ||
        _state['orphans'] == true && rowless().isNotEmpty;
    final pages = <String, _Page>{};
    String? cursor;
    do {
      final data = await api.call('POST', 'data_sources/$id/query', {
        'page_size': 100,
        'start_cursor': ?cursor,
        if (!isFull)
          'filter': {
            'timestamp': 'last_edited_time',
            'last_edited_time': {
              // Notion rounds to whole minutes.
              'on_or_after': lastRun
                  .toUtc()
                  .subtract(const Duration(minutes: 3))
                  .toIso8601String(),
            },
          },
      });
      check();
      for (final raw in data['results'] as List) {
        final page = _Page((raw as Map).cast(), titleKey, store.vault);
        pages[page.id] = page;
        // Recover links after a reinstall instead of duplicating every page.
        final mark = page.mark;
        if (mark == null) continue;
        if (mark.startsWith(_eventMark)) {
          final key = mark.substring(_eventMark.length);
          if (eventRows?.event(key) != null) {
            eventLinks.putIfAbsent(
              key,
              () => {'page': page.id, 'print': page.row.print},
            );
          }
        } else if (store.task(mark) case final task?) {
          links.putIfAbsent(
            task.id,
            () => {'page': page.id, 'print': page.row.print},
          );
        }
      }
      cursor = data['next_cursor'] as String?;
    } while (cursor != null);

    var sent = 0;
    var received = 0;
    var created = 0;

    void save({bool finished = false}) {
      if (_stopped || store.generation != generation) return;
      final isComplete = finished && isFull && syncsEvents(store) == withEvents;
      store.saveModule('notion', {
        ..._state,
        'title': titleKey,
        'columns': _properties.length,
        'links': links,
        'events': eventLinks,
        if (finished) 'read': now.toIso8601String(),
        if (isComplete) 'full': now.toIso8601String(),
      });
    }

    /// Writes a page. False when it no longer exists.
    Future<bool> patch(String page, Json body) async {
      check();
      try {
        await api.call('PATCH', 'pages/$page', body);
        return true;
      } on RequestRefused catch (e) {
        // Deleted pages are archived, and those cannot be edited.
        final gone =
            e.status == 404 || RegExp('archiv|trash').hasMatch(e.message);
        if (!gone) rethrow;
        return false;
      }
    }

    /// The page of a link, or null when nothing was changed or it was removed.
    _Page? pageOf(Json link) {
      final page = pages[link['page']];
      if (page == null && isFull) link['page'] = null;
      return page;
    }

    store.remapListeners.add(remap);
    try {
      _Row row(Task t) => _Row.task(
        t,
        store.project(t.projectId)?.name ?? 'Inbox',
        locked: locked,
      );
      _Row eventRow(String key) => _Row.event(
        eventRows!.event(key)!,
        eventRows.calendarName(key),
        locked: locked,
      );

      for (final e in links.entries.toList()) {
        check();
        final link = e.value;
        final page = pageOf(link);
        // Removed in Notion: stop following it, keep the task.
        if (link['page'] == null) continue;
        final pageId = link['page'] as String;
        final t = store.task(e.key);
        if (t == null) {
          // Taken off this device, which does not finish it.
          if (link['away'] == true) continue;
          if (page?.done != true) {
            await patch(pageId, {
              'properties': {
                'Done': {'checkbox': true},
              },
            });
            sent++;
          }
          links.removeWhere((_, l) => identical(l, link));
          continue;
        }
        link.remove('away');
        if (page?.done == true) {
          store.completeTask(t.id);
          received++;
          final after = store.task(t.id);
          if (after == null) {
            links.removeWhere((_, l) => identical(l, link));
          } else {
            // Repeating: show the next occurrence as open again.
            await patch(pageId, {
              'properties': _toNotion(row(after), titleKey, t.id, done: false),
            });
            link['print'] = row(after).print;
          }
          continue;
        }
        final mine = row(t).print;
        if (mine != link['print']) {
          final kept = await patch(pageId, {
            'properties': _toNotion(row(t), titleKey, t.id, done: false),
          });
          link['print'] = mine;
          if (!kept) link['page'] = null;
          sent++;
        } else if (page != null &&
            page.readable &&
            page.row.print != link['print']) {
          final theirs = page.row;
          store.updateTask(t.id, {
            if (theirs.title.isNotEmpty)
              'content': '${t.isUncompletable ? '* ' : ''}${theirs.title}',
            'priority': theirs.priority,
            if (!locked) 'labels': theirs.labels,
            if (theirs.start == null) 'due': null,
          });
          if (theirs.start != null) {
            store.reschedule(
              t.id,
              theirs.start!,
              withTime: theirs.timed,
              minutes: theirs.minutes,
            );
          }
          // Text typed there in the open is locked on the next run.
          link['print'] = theirs.locked == locked
              ? row(store.task(t.id)!).print
              : theirs.print;
          received++;
        }
      }

      if (eventRows != null) {
        for (final e in eventLinks.entries.toList()) {
          check();
          final link = e.value;
          final page = pageOf(link);
          if (link['page'] == null) continue;
          final pageId = link['page'] as String;
          final event = eventRows.event(e.key);
          if (event == null) {
            // Deleted in the calendar or in the app.
            await patch(pageId, {'in_trash': true});
            eventLinks.remove(e.key);
            sent++;
            continue;
          }
          final mine = eventRow(e.key);
          final theirs = page?.row;
          final edited =
              page != null && page.readable && theirs!.print != link['print'];
          if (edited && mine.print == link['print'] && event.writable) {
            final title = theirs.title.isEmpty ? event.title : theirs.title;
            final dated = theirs.start != null;
            final EventDraft next = dated
                ? theirs.draft(
                    title: title,
                    length: event.allDay
                        ? const Duration(hours: 1)
                        : event.end.difference(event.start),
                    notes: event.notes,
                  )
                : (
                    title: title,
                    start: event.start,
                    end: event.end,
                    allDay: event.allDay,
                    notes: event.notes,
                  );
            eventRows.edit(e.key, next);
            // An event cannot be without a date, so the next run restores it.
            link['print'] = dated && theirs.locked == locked
                ? eventRow(e.key).print
                : theirs.print;
            received++;
          } else if (edited || mine.print != link['print']) {
            final kept = await patch(pageId, {
              'properties': _toNotion(mine, titleKey, '$_eventMark${e.key}'),
            });
            link['print'] = mine.print;
            if (!kept) link['page'] = null;
            sent++;
          }
        }
      }

      // New rows typed in Notion become tasks, or events if they say so.
      final linked = {
        for (final l in links.values) l['page'],
        for (final l in eventLinks.values) l['page'],
      };
      // After connecting again, a row may belong to a task that is here.
      final twins = {
        for (final t in store.tasks)
          if (!links.containsKey(t.id))
            for (final locked in [false, true])
              _Row.task(t, '', locked: locked).print: t.id,
      };
      // An event can come back under another key, such as when its calendar is
      // connected another way.
      final eventTwins = <String, List<String>>{};
      for (final e in eventRows?.all ?? const <CalendarEvent>[]) {
        if (eventLinks.containsKey(e.key)) continue;
        for (final locked in [false, true]) {
          final print = _Row.event(e, '', locked: locked).print;
          (eventTwins[print] ??= []).add(e.key!);
        }
      }
      // One item that a service refuses must not hold up all the others.
      Object? problem;
      var readAgain = false;
      for (final page in pages.values) {
        if (linked.contains(page.id) || page.done || !page.readable) continue;
        final theirs = page.row;
        final mark = page.mark;
        if (theirs.title.isEmpty) continue;
        if (mark?.startsWith(_eventMark) ?? false) {
          if (eventTwins[theirs.print] case final keys? when keys.isNotEmpty) {
            eventLinks[keys.removeLast()] = {
              'page': page.id,
              'print': theirs.print,
            };
          }
          continue;
        }
        final twin = twins.remove(theirs.print);
        if (twin != null && !links.containsKey(twin)) {
          links[twin] = {'page': page.id, 'print': theirs.print};
          continue;
        }
        if (mark != null) continue;
        check();
        if (page.isEvent && addEvent != null && wantsEvents()) {
          if (theirs.start == null) continue;
          final String key;
          try {
            key = await addEvent!(theirs.draft(), page.project);
          } catch (e) {
            problem = e;
            readAgain = true;
            continue;
          }
          final mine = eventRow(key);
          // Without a print the row is written again if this stops here.
          final link = eventLinks[key] = {'page': page.id, 'print': ''};
          await patch(page.id, {
            'properties': _toNotion(mine, titleKey, '$_eventMark$key'),
          });
          link['print'] = mine.print;
          received++;
          continue;
        }
        final task = store.addTask(
          content: theirs.title,
          priority: theirs.priority ?? 4,
          labels: theirs.labels,
        );
        if (theirs.start != null) {
          store.reschedule(
            task,
            theirs.start!,
            withTime: theirs.timed,
            minutes: theirs.minutes,
          );
        }
        links[task] = {
          'page': page.id,
          'print': theirs.locked == locked
              ? row(store.task(task)!).print
              : theirs.print,
        };
        received++;
      }

      Future<Json> make(_Row row, String mark) async {
        check();
        final page = await api.create(
          id,
          mark,
          _toNotion(row, titleKey, mark, done: false),
        );
        sent++;
        return {'page': page, 'print': row.print};
      }

      Future<void> addRowOf(String task) async {
        final t = store.task(task);
        if (t == null || links.containsKey(t.id)) return;
        final link = await make(row(t), t.id);
        links[store.resolve(t.id)] = link;
      }

      Future<void> addRowOfEvent(String key) async {
        if (!wantsEvents() || eventRows!.event(key) == null) return;
        eventLinks[key] = await make(eventRow(key), '$_eventMark$key');
      }

      // What comes next first, then the past backwards.
      final fresh = rowless()
        ..sort((a, b) {
          final (pastA, pastB) = (
            a.end.isBefore(store.today),
            b.end.isBefore(store.today),
          );
          if (pastA != pastB) return pastA ? 1 : -1;
          return pastA
              ? b.start.compareTo(a.start)
              : a.start.compareTo(b.start);
        });
      final jobs = [
        for (final t in store.tasks)
          if (!links.containsKey(t.id)) () => addRowOf(t.id),
        for (final e in fresh) () => addRowOfEvent(e.key!),
      ];
      // Notion answers slower than it accepts requests, so three go at once.
      var next = 0;
      var failed = false;
      var refused = 0;
      Future<void> work() async {
        while (!failed && next < jobs.length) {
          try {
            await jobs[next++]();
          } on RequestRefused catch (e) {
            problem = e;
            if (e.status != 400 || ++refused > 5) {
              failed = true;
              rethrow;
            }
          } catch (_) {
            failed = true;
            rethrow;
          }
          onProgress?.call(++created, jobs.length);
          // iOS can end the app at any time during a long first run.
          if (created % 25 == 0) save();
        }
      }

      await Future.wait([for (var i = 0; i < 3; i++) work()]);
      check();
      if (isFull && eventRows != null) {
        final kept = {for (final l in eventLinks.values) l['page']};
        store.saveModule('notion', {
          ..._state,
          'orphans': pages.values.any(
            (p) =>
                (p.mark?.startsWith(_eventMark) ?? false) &&
                !kept.contains(p.id),
          ),
        });
      }
      save(finished: !readAgain);
      if (problem != null) throw problem!;
    } catch (_) {
      // Links made before a failure must be kept, or rows would double.
      save();
      rethrow;
    } finally {
      store.remapListeners.remove(remap);
    }
    return (sent: sent, received: received);
  }
}

class _Page {
  _Page(this.raw, String titleKey, Vault? vault)
    : _p = (raw['properties'] as Map).cast<String, dynamic>() {
    final text = NotionApi._plain((_p[titleKey] as Map?)?['title']).trim();
    final locked = Vault.isSealed(text);
    final title = locked ? vault?.open(text, 'notion.title') : text;
    readable = title != null;
    final date = (_p['Due'] as Map?)?['date'] as Map?;
    final start = date?['start'] as String?;
    final timed = start != null && start.length > 10;
    DateTime? at(Object? value) {
      final d = DateTime.tryParse('$value');
      return d == null
          ? null
          : timed
          ? d.toLocal()
          : dateOnly(d);
    }

    final from = at(start);
    final to = at(date?['end']);
    final isLinkedEvent = mark?.startsWith(NotionBridge._eventMark) ?? false;
    row = _Row(
      title: title ?? '',
      locked: locked,
      start: from,
      end: from != null && to != null && to.isAfter(from) ? to : null,
      timed: timed,
      priority: isLinkedEvent ? null : _priority,
      labels: [
        for (final o
            in (_p['Labels'] as Map?)?['multi_select'] as List? ?? const [])
          (o as Map)['name'] as String,
      ],
      project: '',
    );
  }

  final Json raw;
  final Json _p;
  late final _Row row;

  /// False when the text is locked with another key.
  late final bool readable;

  String get id => raw['id'] as String;
  bool get isEvent =>
      ((_p['Kind'] as Map?)?['select'] as Map?)?['name'] == 'Event';
  String get project => NotionApi._plain((_p['Project'] as Map?)?['rich_text']);
  bool get done => (_p['Done'] as Map?)?['checkbox'] == true;
  int get _priority {
    final name = ((_p['Priority'] as Map?)?['select'] as Map?)?['name'];
    return const {'P1': 1, 'P2': 2, 'P3': 3}[name] ?? 4;
  }

  /// What the row was made from: a task id, or an event key.
  String? get mark {
    final text = NotionApi._plain((_p['Todoist ID'] as Map?)?['rich_text']);
    return text.isEmpty ? null : text;
  }
}
