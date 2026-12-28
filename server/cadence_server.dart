/// Serves Cadence's web app, and takes its requests to other servers.
///
/// A browser only lets a page read from servers that allow that page, and few
/// podcasts, and no BookOrbit, do. Here everything has one address: the app
/// asks this server, which asks the others.
///
///     dart server/cadence_server.dart
///
/// Settings come from the environment:
///
/// - CADENCE_FILES: the folder with the web app, `web` if left out.
/// - CADENCE_PORT: 8080 if left out.
/// - CADENCE_PASSWORD: asked for once in every browser. Set one when the server
///   can be reached from the internet, or strangers can send requests through.
/// - CADENCE_SERVERS: servers on your own network that Cadence may reach,
///   divided by commas, as in `http://audiobookshelf:80, 192.168.1.10:3000`.
///   Any other private address is refused; public ones need no entry.
///
/// The app was called Canto before. Settings that begin with CANTO_ still work.
///
/// Uses nothing but Dart itself.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const version = String.fromEnvironment('VERSION', defaultValue: '1.0.0');

Future<void> main() async {
  final env = Platform.environment;
  final server = CadenceServer(
    files: Directory(setting(env, 'FILES') ?? 'web'),
    password: setting(env, 'PASSWORD') ?? '',
    servers: (setting(env, 'SERVERS') ?? '')
        .split(RegExp(r'[,\s]+'))
        .where((s) => s.isNotEmpty),
  );
  final port = await server.start(int.parse(setting(env, 'PORT') ?? '8080'));
  stdout.writeln(
    'Cadence $version on port $port'
    '${server.password.isEmpty ? ', without a password' : ''}'
    '${server.own.isEmpty ? '' : ', with ${server.own.join(', ')}'}',
  );
  final stop = StreamGroup.merge([
    ProcessSignal.sigint.watch(),
    if (!Platform.isWindows) ProcessSignal.sigterm.watch(),
  ]);
  await stop.first;
  await server.stop();
  exit(0);
}

/// A setting by its present name, or by the one from when the app was called
/// Canto. A password set back then must not stop counting.
String? setting(Map<String, String> env, String name) =>
    env['CADENCE_$name'] ?? env['CANTO_$name'];

/// What a container sends to stop, or somebody at a keyboard.
abstract final class StreamGroup {
  static Stream<T> merge<T>(List<Stream<T>> all) {
    final out = StreamController<T>();
    for (final s in all) {
      s.listen(out.add);
    }
    return out.stream;
  }
}

/// A refusal in words that the app shows.
class Refusal implements Exception {
  Refusal(this.status, this.message);
  final int status;
  final String message;
}

class CadenceServer {
  CadenceServer({
    required this.files,
    this.password = '',
    Iterable<String> servers = const [],
    this.patience = const Duration(seconds: 60),
  }) : own = {for (final s in servers) _hostAndPort(s)};

  final Directory files;
  final String password;

  /// Hosts with ports that may be private.
  final Set<String> own;
  final Duration patience;

  /// Stands in every address that goes through. Pages of others cannot read
  /// it, so they cannot use this server either.
  final String key = _random();

  /// Headers for what a browser loads by address alone, such as audio.
  final _tickets = <String, Map<String, String>>{};

  HttpServer? _http;
  late final HttpClient _client = HttpClient()
    ..autoUncompress = false
    ..userAgent = 'Cadence/$version'
    ..connectionTimeout = const Duration(seconds: 15)
    ..findProxy = null
    ..connectionFactory = _connect;

  Future<int> start(int port, {InternetAddress? on}) async {
    final http = _http = await HttpServer.bind(
      on ?? InternetAddress.anyIPv4,
      port,
    );
    http
      ..serverHeader = null
      ..autoCompress = false;
    http.listen((r) => unawaited(_answer(r)));
    return http.port;
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _client.close(force: true);
  }

  static String _random() {
    final r = Random.secure();
    return base64Url
        .encode([for (var i = 0; i < 24; i++) r.nextInt(256)])
        .replaceAll('=', '');
  }

  static String _hostAndPort(String address) {
    final u = Uri.parse(address.contains('://') ? address : 'http://$address');
    return '${u.host.toLowerCase()}:${u.port}';
  }

  Future<void> _answer(HttpRequest r) async {
    final out = r.response;
    try {
      final path = r.uri.path;
      // Browsers may still have the app from when it was called Canto.
      if (path == '/cadence.json' || path == '/canto.json') {
        await _about(r);
      } else if (path.startsWith('/through/')) {
        await _through(r);
      } else {
        await _file(r);
      }
    } on Refusal catch (e) {
      await _say(out, e.status, {'message': e.message});
    } on Object catch (e) {
      stderr.writeln('${r.method}: $e');
      await _say(out, 502, {'message': 'The server cannot be reached.'});
    }
  }

  Future<void> _say(
    HttpResponse out,
    int status,
    Object body, {
    String? about,
  }) async {
    try {
      out
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..headers.set('Cache-Control', 'no-store');
      if (about != null) out.headers.set('X-Cadence', about);
      out.write(jsonEncode(body));
    } on StateError {
      // It had begun to answer already.
    }
    await out.close().catchError((Object _) => out);
  }

  /// One guess at a time, and the next has to wait.
  Future<void> _guess = Future.value();

  Future<void> _about(HttpRequest r) async {
    if (r.method == 'GET') {
      return _say(
        r.response,
        200,
        password.isEmpty ? {'through': key} : {'locked': true},
      );
    }
    // Other pages may send forms here, but not JSON.
    if (r.method != 'POST' ||
        r.headers.contentType?.mimeType != 'application/json') {
      throw Refusal(405, 'Not like that.');
    }
    final body = await _read(r, 64 * 1024);
    final j = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    if (j['headers'] case final Map<String, dynamic> headers) {
      if (!_same('${j['through']}', key)) return _stale(r.response);
      final known = j['ticket'];
      final ticket = known is String && _tickets.remove(known) != null
          ? known
          : _random();
      _tickets[ticket] = {for (final e in headers.entries) e.key: '${e.value}'};
      while (_tickets.length > 200) {
        _tickets.remove(_tickets.keys.first);
      }
      return _say(r.response, 200, {'ticket': ticket});
    }
    final before = _guess, done = Completer<void>();
    _guess = done.future;
    try {
      await before;
      if (password.isEmpty || _same('${j['password']}', password)) {
        return await _say(r.response, 200, {'through': key});
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    } finally {
      done.complete();
    }
    throw Refusal(403, 'That is not the password.');
  }

  Future<void> _stale(HttpResponse out) => _say(out, 403, const {
    'message': 'Cadence’s server was started anew. Load the page again.',
  }, about: 'key');

  /// Takes as long for a wrong answer as for a right one.
  static bool _same(String a, String b) {
    final x = utf8.encode(a), y = utf8.encode(b);
    var different = x.length ^ y.length;
    for (var i = 0; i < x.length; i++) {
      different |= x[i] ^ (y.isEmpty ? 0 : y[i % y.length]);
    }
    return different == 0;
  }

  static Future<Uint8List> _read(Stream<List<int>> s, int most) async {
    final b = BytesBuilder(copy: false);
    await for (final part in s) {
      b.add(part);
      if (b.length > most) throw Refusal(413, 'That is too much.');
    }
    return b.takeBytes();
  }

  // Through to other servers.

  static const _notSent = {
    'accept-encoding',
    'connection',
    'content-length',
    'cookie',
    'dnt',
    'forwarded',
    'host',
    'keep-alive',
    'origin',
    'priority',
    'proxy-authorization',
    'proxy-connection',
    'referer',
    'te',
    'trailer',
    'transfer-encoding',
    'upgrade',
    'upgrade-insecure-requests',
    'user-agent',
    'via',
  };
  static const _notGiven = {
    'alt-svc',
    'clear-site-data',
    'connection',
    'content-disposition',
    'content-security-policy',
    'keep-alive',
    'link',
    'nel',
    'proxy-authenticate',
    'refresh',
    'report-to',
    'service-worker-allowed',
    'set-cookie',
    'strict-transport-security',
    'trailer',
    'transfer-encoding',
    'upgrade',
    // Browsers would open a window of their own for it.
    'www-authenticate',
    'x-frame-options',
  };

  /// `/through/<key>/<https>/<host>/<path>?<query>`, or with a ticket behind
  /// the key: `<key>~<ticket>`.
  Future<void> _through(HttpRequest r) async {
    final parts = r.uri.path.split('/');
    if (parts.length < 5) throw Refusal(400, 'That address is not complete.');
    final [given, ...ticket] = parts[2].split('~');
    if (!_same(given, key)) return _stale(r.response);
    if (parts[3] != 'https' && parts[3] != 'http') {
      throw Refusal(400, 'Cadence only goes to web addresses.');
    }
    Uri to;
    try {
      to = Uri.parse(
        '${parts[3]}://${Uri.decodeComponent(parts[4])}'
        '/${parts.skip(5).join('/')}${r.uri.hasQuery ? '?${r.uri.query}' : ''}',
      );
    } on FormatException {
      throw Refusal(400, 'That address is not complete.');
    }
    if (to.host.isEmpty || to.userInfo.isNotEmpty) {
      throw Refusal(400, 'That address is not complete.');
    }

    final headers = <String, List<String>>{};
    r.headers.forEach((name, values) {
      if (_notSent.contains(name) ||
          name.startsWith('sec-') ||
          name.startsWith('x-forwarded') ||
          name.startsWith('x-real')) {
        return;
      }
      headers[name] = values;
    });
    if (ticket.isNotEmpty) {
      final more = _tickets[ticket.first];
      if (more == null) return _stale(r.response);
      for (final e in more.entries) {
        headers[e.key.toLowerCase()] = [e.value];
      }
    }

    final reads = r.method == 'GET' || r.method == 'HEAD';
    HttpClientResponse from;
    for (var hops = 0; ; hops++) {
      from = await _ask(r, to, headers, body: !reads);
      final next = from.headers.value('location');
      if (from.statusCode ~/ 100 != 3 || from.statusCode == 304) break;
      if (next == null) break;
      unawaited(from.drain<void>().catchError((Object _) {}));
      final then = to.resolve(next);
      if (!reads) {
        throw Refusal(
          502,
          'The server has moved to ${then.origin}. Use that address.',
        );
      }
      if (hops == 8) throw Refusal(502, 'The server sends Cadence in circles.');
      if (!then.isScheme('http') && !then.isScheme('https')) {
        throw Refusal(502, 'The server sends Cadence somewhere else.');
      }
      // A sign-in is for the server it was made for.
      if (then.origin != to.origin) headers.remove('authorization');
      to = then;
    }

    final out = r.response..statusCode = from.statusCode;
    out.headers
      ..removeAll('x-frame-options')
      ..removeAll('x-xss-protection');
    from.headers.forEach((name, values) {
      if (_notGiven.contains(name) || name.startsWith('access-control-')) {
        return;
      }
      if (name == 'content-length') return;
      out.headers.set(name, values.length == 1 ? values.first : values);
    });
    out
      ..contentLength = from.contentLength
      ..headers.set('X-Cadence-Url', to.toString())
      // What others send is looked at, never run: it comes from the address
      // that Cadence itself has.
      ..headers.set('Content-Security-Policy', "sandbox; default-src 'none'")
      ..headers.set('X-Content-Type-Options', 'nosniff')
      ..headers.set('Cross-Origin-Resource-Policy', 'same-origin');
    try {
      await out.addStream(from);
      await out.close();
    } on Object {
      // Either side hung up, as a player does when somebody skips ahead.
      await out.close().catchError((Object _) => out);
    }
  }

  Future<HttpClientResponse> _ask(
    HttpRequest r,
    Uri to,
    Map<String, List<String>> headers, {
    required bool body,
  }) async {
    try {
      final q = await _client.openUrl(r.method, to);
      q.followRedirects = false;
      headers.forEach(
        (name, values) => q.headers.set(
          name,
          values.length == 1 ? values.first : values,
          preserveHeaderCase: false,
        ),
      );
      q.headers.set('Accept-Encoding', 'gzip');
      if (body) {
        q.contentLength = r.contentLength;
        await q.addStream(r);
      }
      return await q.close().timeout(
        patience,
        onTimeout: () {
          q.abort();
          throw Refusal(504, '${to.host} takes too long to answer.');
        },
      );
    } on Refusal {
      rethrow;
    } on HandshakeException {
      throw Refusal(502, 'The certificate of ${to.host} is not valid.');
    } on Exception catch (e) {
      stderr.writeln('${to.host}: $e');
      throw Refusal(502, '${to.host} cannot be reached.');
    }
  }

  /// Looks a host up once, and connects to what was found and checked.
  Future<ConnectionTask<Socket>> _connect(
    Uri url,
    String? proxyHost,
    int? proxyPort,
  ) async {
    final found = await InternetAddress.lookup(url.host);
    if (!own.contains('${url.host.toLowerCase()}:${url.port}') &&
        found.any(isPrivate)) {
      throw Refusal(
        403,
        '${url.host}:${url.port} is on a private network. Add it to '
        'CADENCE_SERVERS where Cadence’s server is set up.',
      );
    }
    Socket? open;
    Future<Socket> connect() async {
      Object? problem;
      for (final a in found) {
        try {
          final s = open = await Socket.connect(
            a,
            url.port,
            timeout: const Duration(seconds: 10),
          );
          return url.isScheme('https')
              ? await SecureSocket.secure(s, host: url.host)
              : s;
        } on SocketException catch (e) {
          problem = e;
        }
      }
      throw problem ?? const SocketException('No address');
    }

    return ConnectionTask.fromSocket(connect(), () => open?.destroy());
  }

  /// Addresses that mean something else inside a network than outside of it.
  static bool isPrivate(InternetAddress a) {
    final b = a.rawAddress;
    if (b.length == 4) {
      return switch (b[0]) {
        0 || 10 || 127 => true,
        100 => b[1] >= 64 && b[1] < 128,
        169 => b[1] == 254,
        172 => b[1] >= 16 && b[1] < 32,
        192 => b[1] == 168 || b[1] == 0 && b[2] == 0,
        198 => b[1] == 18 || b[1] == 19,
        >= 224 => true,
        _ => false,
      };
    }
    bool begins(List<int> with_) {
      for (final (i, x) in with_.indexed) {
        if (b[i] != x) return false;
      }
      return true;
    }

    InternetAddress inside(int at) =>
        InternetAddress.fromRawAddress(b.sublist(at, at + 4));
    const none = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    // An address of the old kind, wrapped in a new one.
    if (begins(const [...none, 255, 255]) || begins(const [...none, 0, 0])) {
      return isPrivate(inside(12));
    }
    if (begins(const [0, 0x64, 0xff, 0x9b])) return isPrivate(inside(12));
    if (begins(const [0x20, 0x02])) return isPrivate(inside(2));
    return b[0] & 0xfe == 0xfc || b[0] == 0xfe && b[1] >= 0x80 || b[0] == 0xff;
  }

  // The app itself.

  static const _kinds = {
    'css': 'text/css; charset=utf-8',
    'frag': 'application/octet-stream',
    'html': 'text/html; charset=utf-8',
    'ico': 'image/x-icon',
    'js': 'text/javascript; charset=utf-8',
    'json': 'application/json; charset=utf-8',
    'md': 'text/plain; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'otf': 'font/otf',
    'png': 'image/png',
    'svg': 'image/svg+xml',
    'ttf': 'font/ttf',
    'txt': 'text/plain; charset=utf-8',
    'wasm': 'application/wasm',
    'webp': 'image/webp',
  };

  /// Files made small, by path and time.
  final _small = <String, (DateTime, List<int>)>{};

  Future<void> _file(HttpRequest r) async {
    if (r.method != 'GET' && r.method != 'HEAD') {
      throw Refusal(405, 'Not like that.');
    }
    final parts = [
      for (final p in r.uri.pathSegments)
        if (p.isNotEmpty) p,
    ];
    if (parts.any(
      (p) => p.startsWith('.') || p.contains('/') || p.contains(r'\'),
    )) {
      throw Refusal(404, 'There is nothing here.');
    }
    final name = parts.isEmpty ? 'index.html' : parts.join('/');
    final file = File('${files.path}/$name');
    final stat = file.statSync();
    if (stat.type != FileSystemEntityType.file) {
      throw Refusal(404, 'There is nothing here.');
    }
    final tag =
        '"${stat.size.toRadixString(36)}-'
        '${stat.modified.millisecondsSinceEpoch.toRadixString(36)}"';
    final out = r.response;
    final kind = _kinds[name.split('.').last.toLowerCase()];
    out.headers
      ..set('Content-Type', kind ?? 'application/octet-stream')
      // A new version is seen at once; the same one is not sent twice.
      ..set('Cache-Control', 'no-cache')
      ..set('ETag', tag)
      ..set('Vary', 'Accept-Encoding')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('X-Frame-Options', 'DENY');
    if (r.headers.value('if-none-match') == tag) {
      out.statusCode = 304;
      return out.close().then((_) {});
    }
    List<int>? bytes;
    if ((r.headers.value('accept-encoding') ?? '').contains('gzip') &&
        kind != null &&
        kind != _kinds['png'] &&
        kind != _kinds['webp']) {
      final known = _small[name];
      bytes = known != null && known.$1 == stat.modified ? known.$2 : null;
      if (bytes == null) {
        bytes = gzip.encode(await file.readAsBytes());
        _small[name] = (stat.modified, bytes);
      }
      out.headers.set('Content-Encoding', 'gzip');
    }
    out.contentLength = bytes?.length ?? stat.size;
    if (r.method == 'GET') {
      bytes == null ? await out.addStream(file.openRead()) : out.add(bytes);
    }
    await out.close();
  }
}
