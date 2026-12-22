import 'dart:convert';

import 'package:cadence/data/storage.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/google_calendar.dart';
import 'package:cadence/services/csv.dart';
import 'package:cadence/services/demo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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
        GoogleSession(
          clientId: 'c',
          refreshToken: 'r',
          client: MockClient((request) async {
            requests.add(request);
            if (request.url.path == '/token') {
              refreshes++;
              return http.Response(
                '{"access_token":"a","expires_in":3600}',
                200,
              );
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
        ),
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
}
