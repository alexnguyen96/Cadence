import 'dart:convert';

import 'package:cadence/core/models.dart';
import 'package:cadence/services/secrets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class MemorySecrets implements SecretStore {
  final values = <Secret, String>{};
  @override
  Future<String?> read(Secret key) async => values[key];
  @override
  Future<void> write(Secret key, String? value) async =>
      value == null ? values.remove(key) : values[key] = value;
}

/// The parts of Google's calendar and tasks services that Cadence uses.
class FakeGoogle {
  final calendars = <String, String>{'me': 'Mine'};
  final events = <String, Map<String, Json>>{'me': {}};
  final tasks = <String, Json>{};
  final requests = <http.Request>[];
  bool allowsTasks = true;
  bool forgetsTokens = false;
  bool refusesEdits = false;
  int fullReads = 0;

  /// How many of the next requests lose their connection.
  int cuts = 0;
  int _clock = 0;

  void putEvent(
    String id,
    String title,
    String start,
    String end, {
    String calendar = 'me',
    String? series,
  }) => events[calendar]![id] = {
    'id': id,
    'summary': title,
    'start': {start.length > 10 ? 'dateTime' : 'date': start},
    'end': {end.length > 10 ? 'dateTime' : 'date': end},
    'recurringEventId': ?series,
    '_at': ++_clock,
  };

  void cancelEvent(String id) =>
      events['me']![id] = {'id': id, 'status': 'cancelled', '_at': ++_clock};

  void putTask(String id, String title, {String? due, bool done = false}) =>
      tasks[id] = {
        'id': id,
        'title': title,
        if (due != null) 'due': '${due}T00:00:00.000Z',
        'status': done ? 'completed' : 'needsAction',
        'updated': '${++_clock}',
      };

  Iterable<Json> alive([String calendar = 'me']) =>
      events[calendar]!.values.where((e) => e['status'] != 'cancelled');

  /// Answers the sign-in page like a user who allows everything.
  Future<String> allow(Uri url, String scheme) async =>
      '$scheme:/oauth2redirect?code=x&state=${url.queryParameters['state']}';

  late final client = MockClient((request) async {
    if (cuts > 0) {
      cuts--;
      throw http.ClientException('Bad file descriptor', request.url);
    }
    requests.add(request);
    http.Response json(Object body, [int status = 200]) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), status);
    http.Response error(int status, String message) => json({
      'error': {'message': message},
    }, status);
    final path = request.url.pathSegments;
    final query = request.url.queryParameters;
    final body = request.headers['content-type']?.contains('json') ?? false
        ? request.body.isEmpty
              ? <String, dynamic>{}
              : (jsonDecode(request.body) as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    if (path.last == 'token') {
      return json({
        'access_token': 'a',
        'refresh_token': 'r',
        'expires_in': 3600,
        'scope':
            'https://www.googleapis.com/auth/calendar '
            'https://www.googleapis.com/auth/tasks',
      });
    }
    if (path.last == 'revoke') return json({});

    if (request.url.host == 'tasks.googleapis.com') {
      if (!allowsTasks) return error(403, 'insufficient authentication scopes');
      if (path.last == 'lists') {
        return json({
          'items': [
            {'id': 'l', 'title': 'My Tasks'},
          ],
        });
      }
      final id = path.last;
      switch (request.method) {
        case 'GET':
          return json({
            'items': [
              for (final t in tasks.values)
                if (t['deleted'] != true || query['showDeleted'] == 'true')
                  if (t['status'] != 'completed' ||
                      query['showCompleted'] == 'true')
                    t,
            ],
          });
        case 'POST':
          final next = 'g${++_clock}';
          tasks[next] = {...body, 'id': next, 'updated': '$_clock'};
          return json(tasks[next]!);
        case 'PATCH':
          tasks[id] = {...tasks[id]!, ...body, 'updated': '${++_clock}'};
          return json(tasks[id]!);
        default:
          tasks[id] = {'id': id, 'deleted': true};
          return http.Response('', 204);
      }
    }

    if (path.last == 'calendarList') {
      return json({
        'items': [
          for (final c in calendars.entries)
            {'id': c.key, 'summary': c.value, 'accessRole': 'owner'},
        ],
      });
    }
    if (path.last == 'calendars') {
      calendars['new'] = body['summary'] as String;
      events['new'] = {};
      return json({'id': 'new'});
    }
    final list = events[path[3]]!;
    if (path.last == 'events') {
      if (request.method == 'POST') {
        final id = 'e${++_clock}';
        list[id] = {...body, 'id': id, '_at': _clock};
        return json(list[id]!);
      }
      final token = query['syncToken'];
      if (token != null && forgetsTokens) return error(410, 'gone');
      if (token == null && query['timeMin'] == null) fullReads++;
      return json({
        'items': [
          for (final e in list.values)
            if (token == null
                ? e['status'] != 'cancelled'
                : (e['_at'] as int) > int.parse(token))
              e,
        ],
        'nextSyncToken': '$_clock',
      });
    }
    final id = path.last;
    if (list[id]?['status'] == 'cancelled') return error(410, 'gone');
    if (refusesEdits) return error(403, 'not allowed');
    if (request.method == 'DELETE') {
      list[id] = {'id': id, 'status': 'cancelled', '_at': ++_clock};
      return http.Response('', 204);
    }
    list[id] = {...list[id]!, ...body, '_at': ++_clock};
    return json(list[id]!);
  });
}
