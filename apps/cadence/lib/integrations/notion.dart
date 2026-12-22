import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/vault.dart';
import '../data/store.dart';
import 'calendar_bridge.dart' show CalendarEvent;
import 'event_store.dart';
import 'integration_exception.dart';

class NotionSource {
  const NotionSource(this.id, this.name);
  final String id;
  final String name;
}

class NotionApi {
  NotionApi(this._token, {http.Client? client, this.pause = _defaultPause})
    : _client = client ?? http.Client();

  /// Notion allows about three requests per second.
  static const _defaultPause = Duration(milliseconds: 340);
  final Duration pause;
  final String _token;
  final http.Client _client;

  Future<Json> call(String method, String path, [Json? body]) async {
    for (var attempt = 0; ; attempt++) {
      await Future<void>.delayed(pause);
      final request =
          http.Request(method, Uri.https('api.notion.com', '/v1/$path'))
            ..headers.addAll({
              'Authorization': 'Bearer $_token',
              'Notion-Version': '2025-09-03',
              'Content-Type': 'application/json',
            });
      if (body != null) request.body = jsonEncode(body);
      final response = await http.Response.fromStream(
        await _client.send(request).timeout(const Duration(seconds: 25)),
      );
      if (response.statusCode == 429 && attempt < 4) {
        final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 2;
        await Future<void>.delayed(pause * (3 * wait));
        continue;
      }
      final data = (jsonDecode(utf8.decode(response.bodyBytes)) as Map)
          .cast<String, dynamic>();
      if (response.statusCode >= 300) {
        final message = switch (response.statusCode) {
          401 => 'Notion does not accept this token',
          404 =>
            'Notion can’t find that database. Share it with your integration.',
          _ => 'Notion: ${data['message'] ?? response.statusCode}',
        };
        throw response.statusCode == 401 || response.statusCode >= 500
            ? IntegrationException(message)
            : RequestRefused(message, response.statusCode);
      }
      return data;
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
        end: e.allDay && !e.end.isAfter(e.start) ? null : e.end,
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
  NotionBridge(this.store, this.api, {this.events});

  final AppStore store;
  final NotionApi api;

  /// Events brought in from calendars. They get rows of their own.
  final EventStore? events;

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
      if (store.generation != generation) throw const SyncStopped();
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

    // Reading a large database takes long, so most runs only ask for what
    // changed. Once a day everything is read, which shows removed rows.
    final now = DateTime.now();
    final lastFull = DateTime.tryParse('${_state['full']}');
    final lastRun = DateTime.tryParse('${_state['read']}');
    final isFull =
        lastRun == null ||
        lastFull == null ||
        now.difference(lastFull).inHours >= 24;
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
          if (events?.event(key) != null) {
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
      if (store.generation != generation) return;
      store.saveModule('notion', {
        ..._state,
        'title': titleKey,
        'columns': _properties.length,
        'links': links,
        'events': eventLinks,
        if (finished) 'read': now.toIso8601String(),
        if (finished && isFull) 'full': now.toIso8601String(),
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
      final locked = _locks;
      _Row row(Task t) => _Row.task(
        t,
        store.project(t.projectId)?.name ?? 'Inbox',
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

      final eventRows = events;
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
          final calendar = eventRows.calendarName(e.key);
          final mine = _Row.event(event, calendar, locked: locked);
          final theirs = page?.row;
          final edited =
              page != null && page.readable && theirs!.print != link['print'];
          if (edited && mine.print == link['print'] && event.writable) {
            final start = theirs.start ?? event.start;
            final length = event.end.difference(event.start);
            eventRows.edit(e.key, (
              title: theirs.title.isEmpty ? event.title : theirs.title,
              start: start,
              end:
                  theirs.end ??
                  (theirs.timed
                      ? event.allDay
                            ? start.add(const Duration(hours: 1))
                            : start.add(length)
                      : start),
              allDay: !theirs.timed,
              notes: event.notes,
            ));
            link['print'] = theirs.locked == locked
                ? _Row.event(
                    eventRows.event(e.key)!,
                    calendar,
                    locked: locked,
                  ).print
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

      // New rows typed in Notion become tasks.
      final linked = {
        for (final l in links.values) l['page'],
        for (final l in eventLinks.values) l['page'],
      };
      for (final page in pages.values) {
        if (linked.contains(page.id) || page.mark != null) continue;
        final theirs = page.row;
        if (page.done || !page.readable || theirs.title.isEmpty) continue;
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

      final tasks = [
        for (final t in store.tasks)
          if (!links.containsKey(t.id)) t.id,
      ];
      final from = addDays(store.today, -_repeatsBack);
      final until = addDays(store.today, _repeatsAhead);
      final fresh =
          [
            for (final e in eventRows?.all ?? const <CalendarEvent>[])
              if (!eventLinks.containsKey(e.key) &&
                  (!e.isRepeating ||
                      !e.start.isBefore(from) && e.start.isBefore(until)))
                e,
            // What comes next first, then the past backwards.
          ]..sort((a, b) {
            final (pastA, pastB) = (
              a.end.isBefore(store.today),
              b.end.isBefore(store.today),
            );
            if (pastA != pastB) return pastA ? 1 : -1;
            return pastA
                ? b.start.compareTo(a.start)
                : a.start.compareTo(b.start);
          });
      final total = tasks.length + fresh.length;

      Future<Json> make(_Row row, String mark) async {
        check();
        final page = await api.call('POST', 'pages', {
          'parent': {'type': 'data_source_id', 'data_source_id': id},
          'properties': _toNotion(row, titleKey, mark, done: false),
        });
        sent++;
        onProgress?.call(++created, total);
        // iOS can end the app at any time during a long first run.
        if (created % 25 == 0) save();
        return {'page': page['id'], 'print': row.print};
      }

      for (final task in tasks) {
        final t = store.task(task);
        if (t == null || links.containsKey(t.id)) continue;
        final link = await make(row(t), t.id);
        links[store.resolve(t.id)] = link;
      }
      for (final e in fresh) {
        final now = eventRows!.event(e.key!);
        if (now == null) continue;
        eventLinks[e.key!] = await make(
          _Row.event(now, eventRows.calendarName(e.key!), locked: locked),
          '$_eventMark${e.key}',
        );
      }
      save(finished: true);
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
    final isEvent = mark?.startsWith(NotionBridge._eventMark) ?? false;
    row = _Row(
      title: title ?? '',
      locked: locked,
      start: from,
      end: from != null && to != null && to.isAfter(from) ? to : null,
      timed: timed,
      priority: isEvent ? null : _priority,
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
