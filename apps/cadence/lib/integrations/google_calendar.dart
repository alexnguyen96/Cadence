import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import 'calendar_bridge.dart';

class IntegrationException implements Exception {
  const IntegrationException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// OAuth for an installed app: PKCE, no client secret.
class GoogleAuth {
  GoogleAuth(this.clientId, {http.Client? client})
    : _client = client ?? http.Client();

  final String clientId;
  final http.Client _client;
  final String _verifier = _random(64);
  final String _state = _random(24);

  static const scope = 'https://www.googleapis.com/auth/calendar';

  /// iOS client ids are used back to front as the redirect scheme.
  String get scheme => clientId.split('.').reversed.join('.');
  String get redirect => '$scheme:/oauth2redirect';

  static bool isValidClientId(String id) =>
      RegExp(r'^[\w-]+\.apps\.googleusercontent\.com$').hasMatch(id);

  static String _random(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Uri get authorizeUrl =>
      Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': clientId,
        'redirect_uri': redirect,
        'response_type': 'code',
        'scope': scope,
        'state': _state,
        'code_challenge': base64UrlEncode(
          sha256.convert(ascii.encode(_verifier)).bytes,
        ).replaceAll('=', ''),
        'code_challenge_method': 'S256',
      });

  /// Exchanges the redirect for a refresh token.
  Future<String> finish(String callback) async {
    final query = Uri.parse(callback).queryParameters;
    if (query['state'] != _state) {
      throw const IntegrationException('Google sign-in was interrupted');
    }
    final code = query['code'];
    if (code == null) {
      throw IntegrationException(
        'Google sign-in failed: ${query['error'] ?? 'no code'}',
      );
    }
    final body = await _token(_client, {
      'client_id': clientId,
      'code': code,
      'code_verifier': _verifier,
      'grant_type': 'authorization_code',
      'redirect_uri': redirect,
    });
    final refresh = body['refresh_token'] as String?;
    if (refresh == null) {
      throw const IntegrationException('Google did not grant offline access');
    }
    return refresh;
  }

  static Future<Json> _token(http.Client client, Map<String, String> f) async {
    final response = await client
        .post(Uri.https('oauth2.googleapis.com', '/token'), body: f)
        .timeout(const Duration(seconds: 20));
    final body = (jsonDecode(response.body) as Map).cast<String, dynamic>();
    if (response.statusCode != 200) {
      throw IntegrationException(
        body['error'] == 'invalid_grant'
            ? 'Google access has expired. Connect again.'
            : 'Google sign-in failed: ${body['error_description'] ?? body['error']}',
      );
    }
    return body;
  }
}

class GoogleCalendar implements CalendarBackend {
  GoogleCalendar({
    required this.clientId,
    required this.refreshToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String clientId;
  final String refreshToken;
  final http.Client _client;
  String? _access;
  DateTime _expires = DateTime(0);

  @override
  String get id => 'google';

  Future<Json> _call(
    String method,
    String path, {
    Map<String, String>? query,
    Json? body,
  }) async {
    if (_access == null || DateTime.now().isAfter(_expires)) {
      final token = await GoogleAuth._token(_client, {
        'client_id': clientId,
        'refresh_token': refreshToken,
        'grant_type': 'refresh_token',
      });
      _access = token['access_token'] as String;
      _expires = DateTime.now().add(
        Duration(seconds: ((token['expires_in'] as num?) ?? 3600).toInt() - 60),
      );
    }
    final request =
        http.Request(
            method,
            Uri.https('www.googleapis.com', '/calendar/v3/$path', query),
          )
          ..headers['Authorization'] = 'Bearer $_access'
          ..headers['Content-Type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(const Duration(seconds: 25)),
    );
    if (response.statusCode == 404 || response.statusCode == 410) {
      if (method == 'DELETE') return {};
    }
    if (response.statusCode >= 300) {
      final error = jsonDecode(response.body) as Map;
      throw IntegrationException(
        'Google Calendar: ${(error['error'] as Map?)?['message'] ?? response.statusCode}',
      );
    }
    return response.body.isEmpty
        ? {}
        : (jsonDecode(utf8.decode(response.bodyBytes)) as Map).cast();
  }

  final _colors = <String, int>{};

  @override
  Future<List<CalendarInfo>> calendars() async {
    final data = await _call('GET', 'users/me/calendarList');
    return [
      for (final raw in data['items'] as List? ?? const [])
        () {
          final c = raw as Map;
          final hex = (c['backgroundColor'] as String? ?? '#9A9AA0').substring(
            1,
          );
          final color = 0xFF000000 | int.parse(hex, radix: 16);
          _colors[c['id'] as String] = color;
          return CalendarInfo(
            id: c['id'] as String,
            name:
                (c['summaryOverride'] ?? c['summary'] ?? 'Calendar') as String,
            color: color,
            account: 'Google',
            writable: const {'owner', 'writer'}.contains(c['accessRole']),
          );
        }(),
    ];
  }

  @override
  Future<List<CalendarEvent>> events(
    DateTime from,
    DateTime to,
    Iterable<String> calendarIds,
  ) async {
    if (_colors.isEmpty) await calendars();
    final out = <CalendarEvent>[];
    for (final calendar in calendarIds) {
      String? page;
      do {
        final data = await _call(
          'GET',
          'calendars/${Uri.encodeComponent(calendar)}/events',
          query: {
            'timeMin': from.toUtc().toIso8601String(),
            'timeMax': to.toUtc().toIso8601String(),
            'singleEvents': 'true',
            'maxResults': '1000',
            'pageToken': ?page,
          },
        );
        for (final raw in data['items'] as List? ?? const []) {
          final e = (raw as Map).cast<String, dynamic>();
          if (e['status'] == 'cancelled') continue;
          final start = e['start'] as Map?;
          final end = e['end'] as Map?;
          final allDay = start?['date'] != null;
          final s = DateTime.tryParse('${start?[allDay ? 'date' : 'dateTime']}')
              ?.toLocal();
          final f = DateTime.tryParse('${end?[allDay ? 'date' : 'dateTime']}')
              ?.toLocal();
          if (s == null || f == null) continue;
          out.add(
            CalendarEvent(
              id: e['id'] as String,
              calendarId: calendar,
              title: e['summary'] as String? ?? '(No title)',
              start: s,
              // Google's all-day end date is exclusive.
              end: allDay ? addDays(f, -1) : f,
              allDay: allDay,
              color: _colors[calendar] ?? 0xFF9A9AA0,
              notes: e['description'] as String? ?? '',
              isRepeating: e['recurringEventId'] != null,
            ),
          );
        }
        page = data['nextPageToken'] as String?;
      } while (page != null);
    }
    return out;
  }

  @override
  Future<String> createCalendar(String name) async =>
      (await _call('POST', 'calendars', body: {'summary': name}))['id']
          as String;

  // "date" and "dateTime" exclude each other; the unused one is cleared so an
  // event can change between all-day and timed.
  static Json _body(EventDraft d) => {
    'summary': d.title,
    'description': d.notes,
    'start': d.allDay
        ? {'date': isoDate(d.start), 'dateTime': null}
        : {'dateTime': d.start.toUtc().toIso8601String(), 'date': null},
    'end': d.allDay
        ? {'date': isoDate(addDays(d.end, 1)), 'dateTime': null}
        : {'dateTime': d.end.toUtc().toIso8601String(), 'date': null},
  };

  @override
  Future<String> create(String calendarId, EventDraft draft) async =>
      (await _call(
            'POST',
            'calendars/${Uri.encodeComponent(calendarId)}/events',
            body: _body(draft),
          ))['id']
          as String;

  @override
  Future<void> update(CalendarEvent event, EventDraft draft) => _call(
    'PATCH',
    'calendars/${Uri.encodeComponent(event.calendarId)}/events/${event.id}',
    body: _body(draft),
  );

  @override
  Future<void> delete(CalendarEvent event) => _call(
    'DELETE',
    'calendars/${Uri.encodeComponent(event.calendarId)}/events/${event.id}',
  );
}
