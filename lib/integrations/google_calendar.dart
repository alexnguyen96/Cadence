import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import 'calendar_bridge.dart';
import 'integration_exception.dart';
import 'steady.dart';

export 'integration_exception.dart';

/// The app's own registration with Google, if the build has one. It is an
/// identifier for the sign-in page, not a secret.
const builtInGoogleClient = String.fromEnvironment('GOOGLE_CLIENT_ID');

/// OAuth for an installed app: PKCE, no client secret.
class GoogleAuth {
  GoogleAuth(this.clientId, {http.Client? client})
    : _client = client ?? http.Client();

  final String clientId;
  final http.Client _client;
  final String _verifier = _random(64);
  final String _state = _random(24);

  static const scope = 'https://www.googleapis.com/auth/calendar';
  static const tasksScope = 'https://www.googleapis.com/auth/tasks';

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
        'scope': '$scope $tasksScope',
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
    final granted = '${body['scope'] ?? scope}'.split(' ');
    if (!granted.contains(scope)) {
      throw const IntegrationException(
        'Google did not allow access to your calendar. Try again and leave '
        'the calendar box ticked.',
      );
    }
    final refresh = body['refresh_token'] as String?;
    if (refresh == null) {
      throw const IntegrationException('Google did not grant offline access');
    }
    return refresh;
  }

  static Future<Json> _token(http.Client client, Map<String, String> f) async {
    Future<http.Response> ask() => client
        .post(Uri.https('oauth2.googleapis.com', '/token'), body: f)
        .timeout(const Duration(seconds: 20));
    // A sign-in code only works once.
    final response = f.containsKey('code') ? await ask() : await steady(ask);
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

/// One signed-in Google account.
class GoogleSession {
  GoogleSession({
    required this.clientId,
    required this.refreshToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String clientId;
  final String refreshToken;
  final http.Client _client;
  String? _access;
  DateTime _expires = DateTime(0);

  /// Ends the access on Google's side as well.
  Future<void> revoke() async {
    try {
      await _client
          .post(
            Uri.https('oauth2.googleapis.com', '/revoke'),
            body: {'token': refreshToken},
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // The app forgets the token in any case.
    }
  }

  /// Calls [service] and returns its JSON. A 404 or 410 throws [EventGone].
  Future<Json> call(
    String method,
    String path, {
    Map<String, String>? query,
    Json? body,
    String host = 'www.googleapis.com',
    String service = 'Google Calendar',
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
    Future<http.Response> ask() {
      final request = http.Request(method, Uri.https(host, path, query))
        ..headers['Authorization'] = 'Bearer $_access'
        ..headers['Content-Type'] = 'application/json';
      if (body != null) request.body = jsonEncode(body);
      return answerTo(_client, request);
    }

    final response = method == 'GET' ? await steady(ask) : await ask();
    if (response.statusCode == 404 || response.statusCode == 410) {
      throw const EventGone();
    }
    if (response.statusCode >= 300) {
      String? message;
      try {
        message =
            ((jsonDecode(response.body) as Map)['error'] as Map)['message']
                as String?;
      } catch (_) {}
      throw RequestRefused(
        '$service: ${message ?? response.statusCode}',
        response.statusCode,
      );
    }
    return response.body.isEmpty
        ? {}
        : (jsonDecode(utf8.decode(response.bodyBytes)) as Map).cast();
  }
}

class GoogleCalendar implements ImportBackend {
  GoogleCalendar(this.session);

  final GoogleSession session;

  @override
  String get id => 'google';

  Future<Json> _call(
    String method,
    String path, {
    Map<String, String>? query,
    Json? body,
  }) => session.call(method, '/calendar/v3/$path', query: query, body: body);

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
          final event = _event(calendar, (raw as Map).cast());
          if (event != null) out.add(event);
        }
        page = data['nextPageToken'] as String?;
      } while (page != null);
    }
    return out;
  }

  /// Null for a cancelled event.
  CalendarEvent? _event(String calendar, Json e) {
    if (e['status'] == 'cancelled') return null;
    final start = e['start'] as Map?;
    final end = e['end'] as Map?;
    final allDay = start?['date'] != null;
    DateTime? at(Map? time) =>
        DateTime.tryParse('${time?[allDay ? 'date' : 'dateTime']}')?.toLocal();
    final s = at(start);
    final f = at(end);
    if (s == null || f == null) return null;
    return CalendarEvent(
      id: e['id'] as String,
      calendarId: calendar,
      title: e['summary'] as String? ?? '(No title)',
      start: s,
      // Google's all-day end date is exclusive.
      end: allDay ? addDays(f, -1) : f,
      allDay: allDay,
      color: _colors[calendar] ?? 0xFF9A9AA0,
      notes: e['description'] as String? ?? '',
      place: e['location'] as String? ?? '',
      isRepeating: e['recurringEventId'] != null,
      // Birthdays and events made from mail are managed by Google.
      writable: const {
        null,
        'default',
        'focusTime',
        'outOfOffice',
      }.contains(e['eventType']),
    );
  }

  /// The whole calendar the first time, then only what changed.
  @override
  Future<EventPull> pull(String calendar, String? cursor, DateTime now) async {
    if (_colors.isEmpty) await calendars();
    // Repeating events have no end, so the future has to be cut off. The
    // limit moves along when it comes closer than a year.
    final saved = cursor?.split(' ');
    final limit = saved == null ? null : DateTime.tryParse(saved.first);
    final fresh = limit == null || limit.isBefore(addDays(now, 365));
    final to = fresh ? DateTime(now.year + 2, now.month, now.day) : limit;
    final out = <CalendarEvent>[];
    final gone = <String>{};
    String? page;
    String? token;
    do {
      final Json data;
      try {
        data = await _call(
          'GET',
          'calendars/${Uri.encodeComponent(calendar)}/events',
          query: {
            'singleEvents': 'true',
            'maxResults': '2500',
            if (fresh)
              'timeMax': to.toUtc().toIso8601String()
            else
              'syncToken': saved!.last,
            'pageToken': ?page,
          },
        );
      } on EventGone {
        // Google forgot the token, so everything is read again.
        if (fresh) rethrow;
        return pull(calendar, null, now);
      }
      for (final raw in data['items'] as List? ?? const []) {
        final e = (raw as Map).cast<String, dynamic>();
        if (e['eventType'] == 'workingLocation') continue;
        final event = _event(calendar, e);
        event == null ? gone.add('${e['id']}') : out.add(event);
      }
      page = data['nextPageToken'] as String?;
      token = data['nextSyncToken'] as String?;
    } while (page != null);
    return (
      events: out,
      gone: gone,
      isFull: fresh,
      from: null,
      to: to,
      cursor: token == null ? null : '${isoDate(to)} $token',
    );
  }

  @override
  Future<String> createCalendar(String name) async =>
      (await _call('POST', 'calendars', body: {'summary': name}))['id']
          as String;

  // "date" and "dateTime" exclude each other; the unused one is cleared so an
  // event can change between all-day and timed.
  static Json _body(EventDraft d, [Set<String>? only]) => {
    if (only == null || only.contains('title')) 'summary': d.title,
    if (only == null || only.contains('notes')) 'description': d.notes,
    if (only == null || only.contains('time')) ...{
      'start': d.allDay
          ? {'date': isoDate(d.start), 'dateTime': null}
          : {'dateTime': d.start.toUtc().toIso8601String(), 'date': null},
      'end': d.allDay
          ? {'date': isoDate(addDays(d.end, 1)), 'dateTime': null}
          : {'dateTime': d.end.toUtc().toIso8601String(), 'date': null},
    },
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
  Future<void> update(
    CalendarEvent event,
    EventDraft draft, {
    Set<String>? only,
  }) => _call(
    'PATCH',
    'calendars/${Uri.encodeComponent(event.calendarId)}/events/${event.id}',
    body: _body(draft, only),
  );

  @override
  Future<void> delete(CalendarEvent event) async {
    try {
      await _call(
        'DELETE',
        'calendars/${Uri.encodeComponent(event.calendarId)}/events/${event.id}',
      );
    } on EventGone {
      // Already deleted, which is what was asked for.
    }
  }
}
