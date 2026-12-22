import 'dart:convert';

import 'package:cadence/data/storage.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/google_calendar.dart';
import 'package:cadence/integrations/notion.dart';
import 'package:cadence/services/ai.dart';
import 'package:cadence/services/csv.dart';
import 'package:cadence/services/demo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Stores pages the way Notion returns them.
class FakeNotion {
  final pages = <String, Map<String, dynamic>>{};
  final columns = <String, dynamic>{
    'Name': {'type': 'title'},
  };
  var _next = 0;

  late final client = MockClient((request) async {
    final path = request.url.path;
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(request.body) as Map).cast<String, dynamic>();
    Object reply;
    if (path.endsWith('/query')) {
      reply = {'results': pages.values.toList(), 'next_cursor': null};
    } else if (path.contains('/data_sources/')) {
      for (final e in ((body['properties'] as Map?) ?? {}).entries) {
        columns['${e.key}'] = {'type': (e.value as Map).keys.first};
      }
      reply = {'properties': columns};
    } else if (path.endsWith('/pages')) {
      final id = 'page${_next++}';
      pages[id] = {'id': id, 'properties': _read(body['properties'] as Map)};
      reply = pages[id]!;
    } else {
      final id = path.split('/').last;
      (pages[id]!['properties'] as Map).addAll(
        _read(body['properties'] as Map),
      );
      reply = pages[id]!;
    }
    return http.Response.bytes(utf8.encode(jsonEncode(reply)), 200);
  });

  static Map<String, dynamic> _read(Map properties) => {
    for (final e in properties.entries)
      '${e.key}': {
        for (final v in (e.value as Map).entries)
          '${v.key}': v.key == 'title' || v.key == 'rich_text'
              ? [
                  for (final t in v.value as List)
                    {'plain_text': ((t as Map)['text'] as Map)['content']},
                ]
              : v.value,
      },
  };

  Map prop(String page, String name) =>
      (pages[page]!['properties'] as Map)[name] as Map;
}

void main() {
  final now = DateTime(2026, 3, 4, 10);
  late AppStore store;
  setUp(() {
    store =
        AppStore(
          storage: MemoryStorage(),
          clock: () => now,
          autoSync: false,
          saveDelay: Duration.zero,
        )..startDemo({
          'user': {'id': 'u', 'inbox_project_id': 'inbox'},
          'projects': {
            'inbox': {'id': 'inbox', 'inbox_project': true},
          },
        });
  });

  group('Notion', () {
    late FakeNotion notion;
    late NotionBridge bridge;
    setUp(() async {
      notion = FakeNotion();
      bridge = NotionBridge(
        store,
        NotionApi('t', client: notion.client, pause: Duration.zero),
      );
      await bridge.connect(const NotionSource('ds', 'Tasks'));
    });

    test('adds missing columns and refuses a wrong type', () async {
      expect(
        notion.columns.keys,
        containsAll(['Name', 'Due', 'Priority', 'Done', 'Todoist ID']),
      );
      notion.columns['Due'] = {'type': 'number'};
      await expectLater(
        bridge.connect(const NotionSource('ds', 'Tasks')),
        throwsA(isA<IntegrationException>()),
      );
    });

    test('sends tasks once and brings edits back', () async {
      final id = store.addTask(content: 'Report', priority: 2);
      store.reschedule(
        id,
        DateTime(2026, 3, 5, 9),
        withTime: true,
        minutes: 30,
      );
      expect((await bridge.run()).sent, 1);
      expect(await bridge.run(), (sent: 0, received: 0));

      notion.prop('page0', 'Name')['title'] = [
        {'plain_text': 'Report v2'},
      ];
      notion.prop('page0', 'Priority')['select'] = {'name': 'P1'};
      expect((await bridge.run()).received, 1);
      expect(store.task(id)!.title, 'Report v2');
      expect(store.task(id)!.priority, 1);
      expect(store.task(id)!.due!.date, DateTime(2026, 3, 5, 9));
      expect(await bridge.run(), (sent: 0, received: 0));
    });

    test('done works both ways', () async {
      final a = store.addTask(content: 'A');
      final b = store.addTask(content: 'B');
      await bridge.run();
      final pageOf = {
        for (final p in notion.pages.keys)
          ((notion.prop(p, 'Name')['title'] as List).first
                  as Map)['plain_text']:
              p,
      };
      notion.prop(pageOf['A']!, 'Done')['checkbox'] = true;
      store.completeTask(b);
      await bridge.run();
      expect(store.task(a), isNull);
      expect(notion.prop(pageOf['B']!, 'Done')['checkbox'], isTrue);
    });

    test('a new row becomes one task', () async {
      notion.pages['mine'] = {
        'id': 'mine',
        'properties': {
          'Name': {
            'title': [
              {'plain_text': 'From Notion'},
            ],
          },
          'Due': {
            'date': {'start': '2026-03-09'},
          },
        },
      };
      expect((await bridge.run()).received, 1);
      expect(store.tasks.single.due!.date, DateTime(2026, 3, 9));
      await bridge.run();
      expect(store.tasks, hasLength(1));
      expect(notion.pages, hasLength(1));
    });
  });

  group('Google Calendar', () {
    test(
      'uses PKCE with the reversed client id and checks the state',
      () async {
        final auth = GoogleAuth('123-abc.apps.googleusercontent.com');
        final q = auth.authorizeUrl.queryParameters;
        expect(
          q['redirect_uri'],
          'com.googleusercontent.apps.123-abc:/oauth2redirect',
        );
        expect(q['code_challenge_method'], 'S256');
        expect(q['code_challenge'], hasLength(43));
        await expectLater(
          auth.finish('${q['redirect_uri']}?code=x&state=forged'),
          throwsA(isA<IntegrationException>()),
        );
      },
    );

    test('refreshes once, reads all-day ends as inclusive', () async {
      var refreshes = 0;
      final requests = <http.Request>[];
      final google = GoogleCalendar(
        clientId: 'c',
        refreshToken: 'r',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/token') {
            refreshes++;
            return http.Response('{"access_token":"a","expires_in":3600}', 200);
          }
          if (request.url.path.endsWith('calendarList')) {
            return http.Response(
              '{"items":[{"id":"me","summary":"Mine","accessRole":"owner","backgroundColor":"#112233"}]}',
              200,
            );
          }
          if (request.method == 'GET') {
            return http.Response(
              '{"items":[{"id":"1","summary":"Trip","start":{"date":"2026-03-05"},"end":{"date":"2026-03-07"}},'
              '{"id":"2","status":"cancelled"}]}',
              200,
            );
          }
          return http.Response('{"id":"new"}', 200);
        }),
      );
      final events = await google.events(now, DateTime(2026, 4), ['me']);
      expect(events.single.end, DateTime(2026, 3, 6));
      expect(events.single.color, 0xFF112233);
      final EventDraft draft = (
        title: 'All day',
        start: DateTime(2026, 3, 8),
        end: DateTime(2026, 3, 8),
        allDay: true,
        notes: '',
      );
      expect(await google.create('me', draft), 'new');
      final sent = jsonDecode(requests.last.body) as Map;
      expect((sent['end'] as Map)['date'], '2026-03-09');
      expect(refreshes, 1);
    });
  });

  group('CSV', () {
    test('survives a round trip', () {
      store.startDemo(demoSeed(now));
      final text = TaskCsv.export(store, 'work');
      final copy = store.addProject(name: 'Copy');
      final count = TaskCsv.import(store, copy, text);
      expect(count, store.openCount('work'));
      expect(store.sectionsOf(copy).map((s) => s.name), [
        'Writing',
        'Meetings',
      ]);
      final report = store
          .projectTasks(copy)
          .firstWhere((t) => t.title == 'Finish the quarterly report');
      expect(report.priority, 1);
      expect(report.labels, ['focus']);
      expect(report.durationMinutes, 90);
      expect(report.due!.date, DateTime(2026, 3, 4, 9));
      expect(store.childrenOf(report.id), hasLength(2));
      final sprint = store
          .projectTasks(copy)
          .firstWhere((t) => t.title == 'Plan the sprint');
      expect(sprint.due!.isRecurring, isTrue);
    });

    test('reads quotes and line breaks, refuses other files', () {
      expect(TaskCsv.parse('a,"b ""x"", c\nd",e\r\n'), [
        ['a', 'b "x", c\nd', 'e'],
      ]);
      expect(
        () => TaskCsv.import(store, 'inbox', 'foo,bar\n1,2'),
        throwsFormatException,
      );
    });
  });

  group('AI answers', () {
    test('are read through prose and fences', () {
      final list = AiPlanner.parse(
        'Sure!\n```json\n{"tasks":[{"quickAdd":"Call Mum tomorrow","subtasks":["Find number",{"quickAdd":"Dial"}]},{"quickAdd":" "}]}\n```',
      );
      expect(list.single.quickAdd, 'Call Mum tomorrow');
      expect(list.single.subtasks, ['Find number', 'Dial']);
    });
    test('without tasks are an error', () {
      expect(() => AiPlanner.parse('I cannot help'), throwsFormatException);
      expect(() => AiPlanner.parse('{"tasks":[]}'), throwsFormatException);
    });
  });
}
