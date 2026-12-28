import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// How the web app reaches servers that do not know it.
enum Way {
  /// Not looked for yet, or without a connection.
  unknown,

  /// Straight to each server: the app is just files somewhere, or no web app.
  straight,

  /// Through the server that the app came from, see server/.
  open,

  /// The same, once its password is given.
  locked,
}

/// Takes requests through Cadence's own server, where there is one.
class Through extends http.BaseClient {
  Through(this._inner, this.home, {this.password, this.keep});
  final http.Client _inner;

  /// Where the app is served from, with a slash at its end.
  final Uri home;

  /// Reads the password from the last time, and keeps a new one.
  final Future<String?> Function()? password;
  final Future<void> Function(String password)? keep;

  Way way = Way.unknown;
  String _key = '';

  Uri get _about => home.resolve('cadence.json');

  Future<void>? _finding;

  /// Asks the server the app came from whether it takes requests along.
  Future<void> find() =>
      _finding ??= _find().whenComplete(() => _finding = null);

  Future<void> _find() async {
    final http.Response r;
    try {
      r = await _inner.get(_about).timeout(const Duration(seconds: 6));
    } on Exception {
      // Without a connection the app starts all the same, and asks again.
      return;
    }
    final Object? j;
    try {
      j = r.statusCode == 200 ? jsonDecode(r.body) : null;
    } on FormatException {
      // Some servers answer everything with the app itself.
      way = Way.straight;
      return;
    }
    if (j case {'through': final String key}) {
      _key = key;
      way = Way.open;
    } else if (j case {'locked': true}) {
      way = Way.locked;
      final known = await password?.call();
      if (known != null) await unlock(known);
    } else {
      way = Way.straight;
    }
  }

  /// False for a wrong password.
  Future<bool> unlock(String password) async {
    final j = await _post({'password': password});
    if (j case {'through': final String key}) {
      _key = key;
      way = Way.open;
      await keep?.call(password);
      return true;
    }
    return false;
  }

  Future<Object?> _post(Map<String, Object?> body) async {
    final r = await _inner.post(
      _about,
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    return r.statusCode == 200 ? jsonDecode(r.body) : null;
  }

  /// The address that leads to [url] from here.
  Uri lead(Uri url, {String? ticket}) {
    if (way != Way.open ||
        !url.isScheme('http') && !url.isScheme('https') ||
        url.origin == home.origin) {
      return url;
    }
    final host = url.host.contains(':') ? '[${url.host}]' : url.host;
    final port = url.hasPort ? ':${url.port}' : '';
    return Uri.parse(
      '${home}through/$_key${ticket == null ? '' : '~$ticket'}/${url.scheme}/'
      '${Uri.encodeComponent('$host$port')}'
      '${url.path.isEmpty ? '/' : url.path}'
      '${url.hasQuery ? '?${url.query}' : ''}',
    );
  }

  /// Has [headers] sent along with addresses that carry the ticket, for audio
  /// and pictures, which a browser loads by address alone. An older [ticket]
  /// stays good and gets the new headers.
  Future<String?> ticket(Map<String, String> headers, [String? ticket]) async {
    if (way != Way.open) return null;
    final j = await _post({
      'through': _key,
      'headers': headers,
      'ticket': ?ticket,
    });
    return j is Map ? j['ticket'] as String? : null;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (way == Way.unknown) await find();
    if (way == Way.locked) {
      throw http.ClientException('Cadence’s server wants its password.');
    }
    final body = await request.finalize().toBytes();
    http.Request copy() {
      // Browsers do not send a sign-in that is part of the address.
      final url = request.url, who = url.userInfo;
      final to = lead(who.isEmpty ? url : url.replace(userInfo: ''));
      return http.Request(request.method, to)
        ..headers.addAll(request.headers)
        ..headers.addAll({
          if (who.isNotEmpty)
            'Authorization':
                'Basic ${base64Encode(utf8.encode(Uri.decodeFull(who)))}',
        })
        ..bodyBytes = body;
    }

    final r = await _inner.send(copy());
    if (r.statusCode != 403 || r.headers['x-cadence'] != 'key') return r;
    // The server was started anew and has another key.
    await r.stream.drain<void>();
    await find();
    return _inner.send(copy());
  }

  @override
  void close() => _inner.close();
}

/// There is one on the web, and none elsewhere.
Through? through;

/// [url] as something that the browser may load by itself.
String leadTo(String url) => through?.lead(Uri.parse(url)).toString() ?? url;

/// Whether pages of any server can be read, not only shown.
bool get readsAnything => !kIsWeb || through?.way == Way.open;
