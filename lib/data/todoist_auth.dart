import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import 'todoist_exceptions.dart';

/// Sign-in on Todoist's own login page, for an app without a server: the app
/// registers itself and uses PKCE, so there is no secret to ship.
class TodoistLogin {
  TodoistLogin(this.clientId, {http.Client? client})
    : _client = client ?? http.Client();

  final String clientId;
  final http.Client _client;
  final String _verifier = _random(64);
  final String _state = _random(24);

  static const scheme = 'cadence';

  /// Where Todoist returns to. In a browser that is a page beside the app.
  static final _redirect = kIsWeb
      ? '${Uri.base.resolve('auth.html')}'
      : '$scheme://callback';

  /// `user:write` is for the daily and weekly goals.
  static const _scopes = [
    'data:read_write',
    'data:delete',
    'project:delete',
    'user:write',
  ];

  static String _random(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// Returns the client id of this installation. Todoist limits how often this
  /// may be called, so keep the id.
  static Future<String> register({http.Client? client}) async {
    final body = await _post(
      client ?? http.Client(),
      'register',
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'client_name': 'Cadence',
        'redirect_uris': [_redirect],
        'scope': _scopes.join(' '),
        'grant_types': ['authorization_code', 'refresh_token'],
        'response_types': ['code'],
        'token_endpoint_auth_method': 'none',
      }),
    );
    return body['client_id'] as String;
  }

  Uri get authorizeUrl => Uri.https('app.todoist.com', '/oauth/authorize', {
    'client_id': clientId,
    'redirect_uri': _redirect,
    'response_type': 'code',
    'scope': _scopes.join(','),
    'state': _state,
    'code_challenge': base64UrlEncode(
      sha256.convert(ascii.encode(_verifier)).bytes,
    ).replaceAll('=', ''),
    'code_challenge_method': 'S256',
  });

  /// Exchanges the address Todoist returned to for a session.
  Future<TodoistSession> finish(String callback) async {
    final query = Uri.parse(callback).queryParameters;
    if (query['state'] != _state) {
      throw const TodoistFailure('Todoist sign-in was interrupted. Try again.');
    }
    final code = query['code'];
    if (code == null) {
      throw TodoistFailure(
        query['error'] == 'access_denied'
            ? 'Cadence was not allowed to use your Todoist account.'
            : 'Todoist sign-in failed: ${query['error'] ?? 'no code'}',
      );
    }
    final body = await _post(
      _client,
      'access_token',
      body: {
        'client_id': clientId,
        'grant_type': 'authorization_code',
        'code': code,
        'code_verifier': _verifier,
        'redirect_uri': _redirect,
      },
    );
    // The consent page also offers read-only access.
    final granted = '${body['scope'] ?? _scopes.first}'.split(RegExp('[ ,]+'));
    if (!granted.contains(_scopes.first)) {
      throw const TodoistFailure(
        'Cadence needs full access to add and change tasks. Sign in again and '
        'choose Full access.',
      );
    }
    return TodoistSession._(clientId, client: _client).._accept(body);
  }
}

/// A signed-in installation. Access tokens last an hour, and every renewal also
/// replaces the refresh token: using an old one twice ends the session. So only
/// one renewal runs at a time, and its result is saved before it is used.
class TodoistSession {
  TodoistSession._(
    this._clientId, {
    http.Client? client,
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  factory TodoistSession.restore(
    String saved, {
    http.Client? client,
    DateTime Function()? clock,
  }) {
    final data = (jsonDecode(saved) as Map).cast<String, dynamic>();
    return TodoistSession._(
        data['client_id'] as String,
        client: client,
        clock: clock,
      )
      .._access = data['access'] as String
      .._refresh = data['refresh'] as String?
      .._expires = DateTime.fromMillisecondsSinceEpoch(data['expires'] as int);
  }

  /// Tells a saved session from a personal API token, which is plain text.
  static bool isSaved(String secret) => secret.startsWith('{');

  final String _clientId;
  final http.Client _client;
  final DateTime Function() _clock;
  late String _access;
  late DateTime _expires;
  String? _refresh;
  Future<String>? _renewing;
  bool _closed = false;

  /// Receives the new [encode] after every renewal.
  Future<void> Function(String saved)? onChanged;

  String encode() => jsonEncode({
    'client_id': _clientId,
    'access': _access,
    'refresh': _refresh,
    'expires': _expires.millisecondsSinceEpoch,
  });

  /// A valid access token. [refused] is one Todoist has just turned down.
  Future<String> token({String? refused}) {
    if (_renewing != null) return _renewing!;
    if (_access != refused && _clock().isBefore(_expires)) {
      return Future.value(_access);
    }
    return _renewing = _renew().whenComplete(() => _renewing = null);
  }

  Future<String> _renew() async {
    if (_refresh == null) throw const TodoistUnauthorized();
    final Json body;
    try {
      body = await _post(
        _client,
        'access_token',
        body: {
          'client_id': _clientId,
          'grant_type': 'refresh_token',
          'refresh_token': _refresh!,
        },
      );
    } on TodoistFailure catch (e) {
      if (e.tag == 'invalid_grant' || e.tag == 'invalid_client') {
        throw const TodoistUnauthorized();
      }
      rethrow;
    }
    _accept(body);
    // After signing out, a late answer must not bring the session back.
    if (!_closed) {
      try {
        await onChanged?.call(encode());
      } catch (e) {
        // This run continues with the new token; the next renewal saves again.
        debugPrint('Todoist session not saved: $e');
      }
    }
    return _access;
  }

  void _accept(Json body) {
    _access = body['access_token'] as String;
    // A repeated renewal is answered without a refresh token.
    _refresh = body['refresh_token'] as String? ?? _refresh;
    final seconds = (body['expires_in'] as num?)?.toInt() ?? 3600;
    _expires = _clock().add(Duration(seconds: seconds - 120));
  }

  void close() {
    _closed = true;
    _client.close();
  }
}

Future<Json> _post(
  http.Client client,
  String path, {
  Map<String, String>? headers,
  required Object body,
}) async {
  final http.Response response;
  try {
    response = await client
        .post(
          Uri.https('api.todoist.com', '/oauth/$path'),
          headers: headers,
          body: body,
        )
        .timeout(const Duration(seconds: 20));
  } on TimeoutException {
    throw const TodoistUnreachable();
  } on http.ClientException {
    throw const TodoistUnreachable();
  }
  Json answer = const {};
  try {
    answer = (jsonDecode(utf8.decode(response.bodyBytes)) as Map).cast();
  } catch (_) {}
  if (response.statusCode < 300 && answer.isNotEmpty) return answer;
  if (response.statusCode == 429 || response.statusCode >= 500) {
    throw const TodoistBusy(Duration(seconds: 30));
  }
  throw TodoistFailure(
    'Todoist sign-in failed: '
    '${answer['error_description'] ?? answer['error'] ?? response.statusCode}',
    tag: answer['error'] as String?,
    status: response.statusCode,
  );
}
