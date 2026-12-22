import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../data/store.dart';
import 'google_calendar.dart' show IntegrationException;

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
        throw IntegrationException(switch (response.statusCode) {
          401 => 'Notion does not accept this token',
          404 =>
            'Notion can’t find that database. Share it with your integration.',
          _ => 'Notion: ${data['message'] ?? response.statusCode}',
        });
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

/// Two-way sync between tasks and one Notion database.
class NotionBridge {
  NotionBridge(this.store, this.api);

  final AppStore store;
  final NotionApi api;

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
    'Todoist ID': {'rich_text': <String, dynamic>{}},
  };

  Json get _state => store.module('notion');
  String? get source => _state['source'] as String?;

  /// Adds the columns Cadence needs and leaves every other column alone.
  Future<void> connect(NotionSource choice) async {
    final data = await api.call('GET', 'data_sources/${choice.id}');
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
      await api.call('PATCH', 'data_sources/${choice.id}', {
        'properties': missing,
      });
    }
    store.saveModule('notion', {
      'source': choice.id,
      'name': choice.name,
      'title': title,
      'links': <String, dynamic>{},
    });
  }

  void disconnect() => store.saveModule('notion', <String, dynamic>{});

  static String _print(Task t) => jsonEncode([
    t.title,
    t.due == null
        ? null
        : t.due!.hasTime
        ? isoDateTime(t.due!.date)
        : isoDate(t.due!.date),
    t.priority,
    [...t.labels]..sort(),
  ]);

  static String _pagePrint(_Page p) => jsonEncode([
    p.title,
    p.due == null
        ? null
        : p.timed
        ? isoDateTime(p.due!)
        : isoDate(p.due!),
    p.priority,
    [...p.labels]..sort(),
  ]);

  Json _toNotion(Task t, String title) {
    final due = t.due;
    Json text(String value) => {
      'rich_text': [
        {
          'text': {
            'content': value.length > 1900 ? value.substring(0, 1900) : value,
          },
        },
      ],
    };
    return {
      title: {
        'title': [
          {
            'text': {'content': t.title},
          },
        ],
      },
      'Due': {
        'date': due == null
            ? null
            : {
                'start': due.hasTime
                    ? due.date.toUtc().toIso8601String()
                    : isoDate(due.date),
                if (due.hasTime && t.durationMinutes != null)
                  'end': t.end!.toUtc().toIso8601String(),
              },
      },
      'Priority': {
        'select': {'name': 'P${t.priority}'},
      },
      'Done': {'checkbox': false},
      'Project': text(store.project(t.projectId)?.name ?? 'Inbox'),
      'Labels': {
        'multi_select': [
          for (final l in t.labels) {'name': l.replaceAll(',', ' ')},
        ],
      },
      'Todoist ID': text(t.id),
    };
  }

  /// Runs one pass. [onProgress] reports finished and total page writes.
  Future<({int sent, int received})> run({
    void Function(int done, int total)? onProgress,
  }) async {
    final id = source;
    if (id == null) return (sent: 0, received: 0);
    final title = _state['title'] as String;
    final links = {
      for (final e in ((_state['links'] as Map?) ?? const {}).entries)
        store.resolve('${e.key}'): Map<String, dynamic>.from(e.value as Map),
    };
    final pages = <String, _Page>{};
    String? cursor;
    do {
      final data = await api.call('POST', 'data_sources/$id/query', {
        'page_size': 100,
        'start_cursor': ?cursor,
      });
      for (final raw in data['results'] as List) {
        final page = _Page((raw as Map).cast(), title);
        pages[page.id] = page;
        // Recover links after a reinstall instead of duplicating every page.
        final task = page.taskId == null ? null : store.task(page.taskId!);
        if (task != null && !links.containsKey(task.id)) {
          links[task.id] = {'page': page.id, 'print': _pagePrint(page)};
        }
      }
      cursor = data['next_cursor'] as String?;
    } while (cursor != null);

    var sent = 0;
    var received = 0;
    final linked = {for (final l in links.values) l['page']};
    final fresh = store.tasks.where((t) => !links.containsKey(t.id)).toList();
    final total = fresh.length;
    var created = 0;

    try {
      for (final e in links.entries.toList()) {
        final page = pages[e.value['page']];
        final t = store.task(e.key);
        if (page == null) {
          // Removed in Notion: stop following it, keep the task in Todoist.
          e.value['page'] = null;
          continue;
        }
        if (t == null) {
          if (!page.done) {
            await api.call('PATCH', 'pages/${page.id}', {
              'properties': {
                'Done': {'checkbox': true},
              },
            });
            sent++;
          }
          links.remove(e.key);
          continue;
        }
        if (page.done) {
          store.completeTask(t.id);
          received++;
          final after = store.task(t.id);
          if (after == null) {
            links.remove(e.key);
          } else {
            // Repeating: show the next occurrence as open again.
            await api.call('PATCH', 'pages/${page.id}', {
              'properties': _toNotion(after, title),
            });
            e.value['print'] = _print(after);
          }
          continue;
        }
        final mine = _print(t);
        final theirs = _pagePrint(page);
        if (mine != e.value['print']) {
          await api.call('PATCH', 'pages/${page.id}', {
            'properties': _toNotion(t, title),
          });
          e.value['print'] = mine;
          sent++;
        } else if (theirs != e.value['print']) {
          store.updateTask(t.id, {
            if (page.title.isNotEmpty) 'content': page.title,
            'priority': page.priority,
            'labels': page.labels,
            if (page.due == null) 'due': null,
          });
          if (page.due != null) {
            store.reschedule(
              t.id,
              page.due!,
              withTime: page.timed,
              minutes: page.minutes,
            );
          }
          e.value['print'] = _print(store.task(t.id)!);
          received++;
        }
      }

      // New rows typed in Notion become tasks.
      for (final page in pages.values) {
        if (linked.contains(page.id) || page.taskId != null) continue;
        if (page.done || page.title.isEmpty) continue;
        final task = store.addTask(
          content: page.title,
          priority: page.priority,
          labels: page.labels,
        );
        if (page.due != null) {
          store.reschedule(
            task,
            page.due!,
            withTime: page.timed,
            minutes: page.minutes,
          );
        }
        links[task] = {'page': page.id, 'print': _print(store.task(task)!)};
        received++;
      }

      for (final t in fresh) {
        final page = await api.call('POST', 'pages', {
          'parent': {'type': 'data_source_id', 'data_source_id': id},
          'properties': _toNotion(t, title),
        });
        links[t.id] = {'page': page['id'], 'print': _print(t)};
        sent++;
        onProgress?.call(++created, total);
      }
    } finally {
      store.saveModule('notion', {..._state, 'links': links});
    }
    return (sent: sent, received: received);
  }
}

class _Page {
  _Page(this.raw, String titleKey)
    : _p = (raw['properties'] as Map).cast<String, dynamic>() {
    title = NotionApi._plain((_p[titleKey] as Map?)?['title']).trim();
    final date = (_p['Due'] as Map?)?['date'] as Map?;
    final start = date?['start'] as String?;
    final parsed = start == null ? null : DateTime.tryParse(start);
    timed = start != null && start.length > 10;
    due = parsed == null
        ? null
        : timed
        ? parsed.toLocal()
        : dateOnly(parsed);
    final end = DateTime.tryParse('${date?['end']}')?.toLocal();
    minutes = timed && end != null && due != null && end.isAfter(due!)
        ? end.difference(due!).inMinutes
        : null;
  }

  final Json raw;
  final Json _p;
  late final String title;
  late final DateTime? due;
  late final bool timed;
  late final int? minutes;

  String get id => raw['id'] as String;
  bool get done => (_p['Done'] as Map?)?['checkbox'] == true;
  int get priority {
    final name = ((_p['Priority'] as Map?)?['select'] as Map?)?['name'];
    return const {'P1': 1, 'P2': 2, 'P3': 3}[name] ?? 4;
  }

  List<String> get labels => [
    for (final o
        in (_p['Labels'] as Map?)?['multi_select'] as List? ?? const [])
      (o as Map)['name'] as String,
  ];
  String? get taskId {
    final text = NotionApi._plain((_p['Todoist ID'] as Map?)?['rich_text']);
    return text.isEmpty ? null : text;
  }
}
