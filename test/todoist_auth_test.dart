import 'dart:convert';

import 'package:cadence/data/todoist_api.dart';
import 'package:cadence/data/todoist_auth.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

/// Todoist's token rules: each renewal replaces the refresh token, and a spent
/// one still answers for a short while, without a new refresh token.
class FakeTokens {
  var access = 'a0';
  var refresh = 'r0';
  var spent = <String>{};
  var renewals = 0;
  var offline = false;
  final calls = <(String, String)>[];

  late final client = MockClient((request) async {
    if (offline) throw http.ClientException('offline');
    if (request.url.path == '/oauth/access_token') {
      final sent = request.bodyFields['refresh_token'];
      expect(request.bodyFields['client_id'], 'tdd_1');
      await Future<void>.delayed(Duration.zero);
      if (spent.contains(sent)) {
        return _json({'access_token': access, 'expires_in': 3600});
      }
      if (sent != refresh) return _json({'error': 'invalid_grant'}, 400);
      spent.add(refresh);
      renewals++;
      access = 'a$renewals';
      refresh = 'r$renewals';
      return _json({
        'access_token': access,
        'refresh_token': refresh,
        'expires_in': 3600,
      });
    }
    calls.add((request.headers['Authorization']!, request.body));
    return request.headers['Authorization'] == 'Bearer $access'
        ? _json({'ok': true})
        : _json({'error': 'Unauthorized'}, 401);
  });
}

void main() {
  group('signing in', () {
    Map<String, String>? exchanged;
    MockClient answering(Map<String, dynamic> body, [int status = 200]) =>
        MockClient((request) async {
          exchanged = request.bodyFields;
          return _json(body, status);
        });

    setUp(() => exchanged = null);

    test('registers an app without a secret', () async {
      late Map<String, dynamic> sent;
      final id = await TodoistLogin.register(
        client: MockClient((request) async {
          expect('${request.url}', 'https://api.todoist.com/oauth/register');
          sent = (jsonDecode(request.body) as Map).cast();
          return _json({'client_id': 'tdd_1'}, 201);
        }),
      );
      expect(id, 'tdd_1');
      expect(sent['redirect_uris'], ['cadence://callback']);
      expect(sent['token_endpoint_auth_method'], 'none');
      expect(sent['grant_types'], contains('refresh_token'));
    });

    test('exchanges the code with the matching verifier', () async {
      final login = TodoistLogin(
        'tdd_1',
        client: answering({
          'access_token': 'a',
          'refresh_token': 'r',
          'expires_in': 3600,
          'scope': 'data:read_write data:delete',
        }),
      );
      final page = login.authorizeUrl.queryParameters;
      expect(login.authorizeUrl.host, 'app.todoist.com');
      expect(page['scope'], startsWith('data:read_write,'));
      final session = await login.finish(
        'cadence://callback?code=abc&state=${page['state']}',
      );
      expect(exchanged!['code'], 'abc');
      expect(exchanged!['redirect_uri'], page['redirect_uri']);
      expect(
        base64UrlEncode(
          sha256.convert(ascii.encode(exchanged!['code_verifier']!)).bytes,
        ).replaceAll('=', ''),
        page['code_challenge'],
      );
      expect(TodoistSession.isSaved(session.encode()), isTrue);
      expect(TodoistSession.isSaved('0123456789abcdef'), isFalse);
      expect(await TodoistSession.restore(session.encode()).token(), 'a');
    });

    test('ignores an answer to another request', () async {
      final login = TodoistLogin('tdd_1', client: answering({}));
      await expectLater(
        login.finish('cadence://callback?code=abc&state=other'),
        throwsA(isA<TodoistFailure>()),
      );
      expect(exchanged, isNull);
    });

    test('explains a refusal and read-only access', () async {
      final login = TodoistLogin(
        'tdd_1',
        client: answering({
          'access_token': 'a',
          'refresh_token': 'r',
          'scope': 'data:read',
        }),
      );
      final state = login.authorizeUrl.queryParameters['state'];
      Matcher says(String text) => throwsA(
        isA<TodoistFailure>().having(
          (e) => e.message,
          'message',
          contains(text),
        ),
      );
      await expectLater(
        login.finish('cadence://callback?error=access_denied&state=$state'),
        says('not allowed'),
      );
      await expectLater(
        login.finish('cadence://callback?code=abc&state=$state'),
        says('Full access'),
      );
    });
  });

  group('a session', () {
    late FakeTokens server;
    late DateTime now;
    late List<String> saved;

    TodoistSession open([String refresh = 'r0']) => TodoistSession.restore(
      jsonEncode({
        'client_id': 'tdd_1',
        'access': 'a0',
        'refresh': refresh,
        'expires': now.add(const Duration(minutes: 50)).millisecondsSinceEpoch,
      }),
      client: server.client,
      clock: () => now,
    )..onChanged = (s) async => saved.add(s);

    String? refreshIn(String s) => (jsonDecode(s) as Map)['refresh'] as String?;

    setUp(() {
      server = FakeTokens();
      now = DateTime(2026, 12, 23, 10);
      saved = [];
    });

    test('is used as it is while it is valid', () async {
      expect(await open().token(), 'a0');
      expect(server.renewals, 0);
    });

    test('is renewed once for calls at the same time, and saved', () async {
      final session = open();
      now = now.add(const Duration(hours: 1));
      expect(await Future.wait([session.token(), session.token()]), [
        'a1',
        'a1',
      ]);
      expect(server.renewals, 1);
      expect(saved.map(refreshIn), ['r1']);
      now = now.add(const Duration(hours: 1));
      expect(await session.token(), 'a2');
      expect(saved.map(refreshIn), ['r1', 'r2']);
    });

    test('renews and repeats a refused call', () async {
      final api = TodoistApi.withSession(open(), client: server.client);
      server.access = 'changed';
      expect(await api.post('tasks', {'content': 'Write'}), {'ok': true});
      expect(server.calls.map((c) => c.$1), ['Bearer a0', 'Bearer a1']);
      expect(server.calls[0].$2, server.calls[1].$2);
    });

    test('ends when Todoist has revoked it', () async {
      final api = TodoistApi.withSession(
        open('revoked'),
        client: server.client,
      );
      server.access = 'changed';
      await expectLater(api.get('tasks'), throwsA(isA<TodoistUnauthorized>()));
      expect(saved, isEmpty);
    });

    test('keeps its refresh token when the answer has none', () async {
      server.spent.add('r0');
      server.access = 'a1';
      final session = open();
      expect(await session.token(refused: 'a0'), 'a1');
      expect(refreshIn(saved.single), 'r0');
    });

    test('survives being offline', () async {
      final session = open();
      now = now.add(const Duration(hours: 1));
      server.offline = true;
      await expectLater(session.token(), throwsA(isA<TodoistUnreachable>()));
      server.offline = false;
      expect(await session.token(), 'a1');
    });

    test('is not saved again after signing out', () async {
      final session = open();
      now = now.add(const Duration(hours: 1));
      final late = session.token();
      session.close();
      await late.catchError((_) => '');
      expect(saved, isEmpty);
    });
  });
}
