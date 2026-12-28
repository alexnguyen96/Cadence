import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../core/models.dart';

/// How the app names itself to every server it talks to.
const appVersion = String.fromEnvironment('VERSION', defaultValue: '1.0.0');
const userAgent = 'Cadence/$appVersion';

/// Browsers name themselves, and ask the server for permission when a page
/// tries to.
const agentHeader = kIsWeb ? <String, String>{} : {'User-Agent': userAgent};

/// A failure in words meant for the person using the app.
class ServerException implements Exception {
  const ServerException(this.message, {this.status = 0, this.code});
  final String message;

  /// The HTTP status, or 0 when nothing answered.
  final int status;
  final String? code;

  bool get isOffline => status == 0;
  bool get isSignedOut => status == 401;

  @override
  String toString() => message;
}

/// The tokens of a sign-in. An API key has no [refresh].
class Session {
  const Session({required this.access, this.refresh, this.expires});
  factory Session.fromJson(Json j) => Session(
    access: j['access'] as String,
    refresh: j['refresh'] as String?,
    expires: DateTime.tryParse(j['expires'] as String? ?? ''),
  );
  final String access;
  final String? refresh;
  final DateTime? expires;

  bool get isDue =>
      refresh != null &&
      expires != null &&
      expires!.difference(DateTime.now()) < const Duration(minutes: 1);

  Json toJson() => {
    'access': access,
    'refresh': ?refresh,
    'expires': ?expires?.toIso8601String(),
  };
}

/// Asks again when nothing answers, for what does no harm if it arrives twice.
/// A connection that was left open may have died while the phone slept, and
/// there is no network for a moment after it wakes up.
Future<T> insist<T>(Future<T> Function() ask, {int times = 2}) async {
  for (var i = 0; ; i++) {
    try {
      return await ask();
    } on TimeoutException {
      rethrow;
    } on Exception {
      if (i >= times) rethrow;
      await Future<void>.delayed(Duration(milliseconds: i == 0 ? 400 : 1600));
    }
  }
}

/// JSON requests to one server, signed in when there is a [session].
class Api {
  Api(
    this.base,
    this.client, {
    this.session,
    this.onSession,
    this.renew,
    this.name,
    this.repeats = false,
  });

  final String base;

  /// What people call it, if not by its address.
  final String? name;

  /// Whether what is posted here may arrive twice without harm.
  final bool repeats;
  final http.Client client;
  Session? session;

  /// Called with a renewed session, to keep it.
  final Future<void> Function(Session)? onSession;

  /// Trades the refresh token for a new session.
  final Future<Session> Function(Session old)? renew;

  Future<void>? _renewing;

  static const _patience = Duration(seconds: 25);

  Uri uri(String path, [Map<String, Object?>? query]) {
    final full = Uri.parse('$base$path');
    if (query == null) return full;
    return full.replace(
      queryParameters: {
        ...full.queryParameters,
        for (final e in query.entries)
          if (e.value != null) e.key: '${e.value}',
      },
    );
  }

  Map<String, String> get headers => {
    ...agentHeader,
    if (session != null) 'Authorization': 'Bearer ${session!.access}',
  };

  /// Headers with a token that is good for a while.
  Future<Map<String, String>> freshHeaders() async {
    if (session?.isDue ?? false) await _renew();
    return headers;
  }

  Future<dynamic> get(String path, [Map<String, Object?>? query]) =>
      send('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body]) =>
      send('POST', path, body: body ?? const {});
  Future<dynamic> patch(String path, Object body) =>
      send('PATCH', path, body: body);
  Future<dynamic> put(String path, Object body) =>
      send('PUT', path, body: body);
  Future<dynamic> delete(String path, [Object? body]) =>
      send('DELETE', path, body: body);

  Future<dynamic> send(
    String method,
    String path, {
    Map<String, Object?>? query,
    Object? body,
    Map<String, String> extra = const {},
    bool signed = true,
  }) async {
    final response = await _answer(
      method,
      uri(path, query),
      body,
      extra,
      signed,
    );
    if (response.statusCode ~/ 100 != 2) throw _failure(response);
    if (response.bodyBytes.isEmpty) return null;
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    try {
      return jsonDecode(text);
    } on FormatException {
      if (text.trimLeft().startsWith('<')) {
        throw const ServerException(
          'That address answers with a web page instead of this server. Check '
          'the address, and that no login page stands in front of it.',
          status: 406,
        );
      }
      return text;
    }
  }

  /// Bytes out, bytes in. Null when the server has nothing newer.
  Future<Uint8List?> binary(
    String method,
    String path, {
    Uint8List? body,
    bool signed = true,
  }) async {
    const kind = 'application/octet-stream';
    final r = await _answer(method, uri(path), body, const {
      'Content-Type': kind,
      'Accept': kind,
    }, signed);
    if (r.statusCode == 304) return null;
    if (r.statusCode ~/ 100 != 2) throw _failure(r);
    return r.bodyBytes;
  }

  Future<http.Response> _answer(
    String method,
    Uri url,
    Object? body,
    Map<String, String> extra,
    bool signed,
  ) async {
    if (signed && (session?.isDue ?? false)) await _renew();
    final r = await _once(method, url, body, extra, signed);
    if (r.statusCode != 401 || !signed || session?.refresh == null) return r;
    await _renew();
    return _once(method, url, body, extra, signed);
  }

  Future<http.Response> _once(
    String method,
    Uri url,
    Object? body,
    Map<String, String> extra,
    bool signed,
  ) async {
    Future<http.Response> ask() async {
      final request = http.Request(method, url)
        ..headers.addAll(signed ? headers : agentHeader)
        ..headers.addAll(extra);
      if (body is Uint8List) {
        request.bodyBytes = body;
      } else if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      return http.Response.fromStream(
        await client.send(request).timeout(_patience),
      ).timeout(_patience);
    }

    try {
      return await insist(
        ask,
        times: repeats && method != 'DELETE'
            ? 2
            : method == 'GET'
            ? 1
            : 0,
      );
    } on TimeoutException {
      throw ServerException(
        '${name ?? 'The server'} takes too long to answer.',
      );
    } on Exception {
      // The exception's own text is about sockets, not about what to do.
      throw ServerException('${name ?? url.host} cannot be reached.');
    }
  }

  /// Many requests can find out at once that the token ran out; one renews it.
  Future<void> _renew() =>
      _renewing ??= _doRenew().whenComplete(() => _renewing = null);

  Future<void> _doRenew() async {
    final old = session;
    if (old?.refresh == null || renew == null) return;
    final next = await renew!(old!);
    session = next;
    await onSession?.call(next);
  }

  static ServerException _failure(http.Response r) {
    String? message, code;
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Json;
      final m = j['message'] ?? j['error'] ?? j['errorMessage'];
      message = m is List ? m.join('. ') : m as String?;
      code = j['errorCode'] as String?;
    } catch (_) {
      final text = r.body.trim();
      if (text.isNotEmpty && text.length < 160 && !text.startsWith('<')) {
        message = text;
      }
    }
    return ServerException(
      switch (r.statusCode) {
        401 => message ?? 'The sign-in is no longer valid.',
        403 => message ?? 'This account is not allowed to do that.',
        404 => 'The server does not have that.',
        429 => 'Too many attempts. Wait a minute, then try again.',
        >= 500 => 'The server has a problem (${r.statusCode}).',
        _ => message ?? 'The server answered ${r.statusCode}.',
      },
      status: r.statusCode,
      code: code,
    );
  }
}

/// An address as typed, made complete: `books.local:3000/` gets its `http://`
/// and loses its last slash.
String cleanAddress(String typed) {
  var s = typed.trim().replaceAll(RegExp(r'/+$'), '');
  if (s.isEmpty) return s;
  if (!s.contains('://')) {
    final host = s.split('/').first.split(':').first;
    final local =
        host == 'localhost' ||
        host.endsWith('.local') ||
        !host.contains('.') ||
        RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(host);
    s = '${local ? 'http' : 'https'}://$s';
  }
  return s;
}

/// When a token says it runs out.
DateTime? jwtExpiry(String token) {
  try {
    final body = utf8.decode(
      base64Url.decode(base64Url.normalize(token.split('.')[1])),
    );
    final exp = (jsonDecode(body) as Json)['exp'] as int;
    return DateTime.fromMillisecondsSinceEpoch(exp * 1000);
  } catch (_) {
    return null;
  }
}
