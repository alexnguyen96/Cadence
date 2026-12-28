import 'dart:convert';
import 'dart:io';

import 'package:cadence/servers/through.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../server/cadence_server.dart';

/// A server on the net that writes down what it is asked.
class _Other {
  final asked = <HttpRequest>[];
  final bodies = <String>[];
  late HttpServer _http;
  int get port => _http.port;
  String get base => 'http://127.0.0.1:$port';

  Future<void> start([String? moved]) async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen((r) async {
      asked.add(r);
      bodies.add(await utf8.decodeStream(r));
      final out = r.response;
      out.headers
        ..set('set-cookie', 'a=b')
        ..set('access-control-allow-origin', '*')
        ..set('x-own', 'yes');
      switch (r.uri.path) {
        case '/moved':
          out
            ..statusCode = 302
            ..headers.set('location', moved ?? '/feed.xml?x=1');
        case '/circle':
          out
            ..statusCode = 302
            ..headers.set('location', '/circle');
        case '/audio':
          final range = r.headers.value('range');
          out
            ..statusCode = range == null ? 200 : 206
            ..headers.contentType = ContentType('audio', 'mpeg')
            ..write(range == null ? '0123456789' : '234');
        case '/no':
          out.statusCode = 404;
        default:
          out.write('${r.method} ${r.uri}');
      }
      await out.close();
    });
  }

  Future<void> stop() => _http.close(force: true);
}

void main() {
  late Directory files;
  late _Other other;
  late http.Client net;
  final open = <CadenceServer>[];

  Future<Uri> serve({
    String password = '',
    bool known = true,
    int port = 0,
  }) async {
    final s = CadenceServer(
      files: files,
      password: password,
      servers: [if (known) other.base],
    );
    open.add(s);
    final at = await s.start(port, on: InternetAddress.loopbackIPv4);
    return Uri.parse('http://127.0.0.1:$at/');
  }

  setUp(() async {
    files = Directory.systemTemp.createTempSync('cadence');
    File('${files.path}/index.html').writeAsStringSync('<p>Cadence</p>');
    File('${files.path}/.secret').writeAsStringSync('no');
    Directory('${files.path}/a').createSync();
    File('${files.path}/a/main.js').writeAsStringSync('x' * 5000);
    other = _Other();
    await other.start();
    net = http.Client();
  });

  tearDown(() async {
    net.close();
    for (final s in open) {
      await s.stop();
    }
    open.clear();
    await other.stop();
    files.deleteSync(recursive: true);
  });

  test('serves the app, and nothing beside it', () async {
    final home = await serve();
    final r = await net.get(home);
    expect(r.body, '<p>Cadence</p>');
    expect(r.headers['content-type'], startsWith('text/html'));
    final js = await net.get(home.resolve('a/main.js'));
    expect(js.body.length, 5000);
    final again = await net.get(
      home.resolve('a/main.js'),
      headers: {'If-None-Match': js.headers['etag']!},
    );
    expect(again.statusCode, 304);
    for (final path in [
      '.secret',
      'a',
      'none.js',
      '%2e%2e/%2e%2e/etc/passwd',
      '..%2f..%2fetc/passwd',
      'a%5c..%5c.secret',
    ]) {
      expect((await net.get(home.resolve(path))).statusCode, 404, reason: path);
    }
  });

  test('takes requests along as they are', () async {
    final way = Through(net, await serve());
    await way.find();
    expect(way.way, Way.open);
    final r = await way.post(
      Uri.parse('${other.base}/api/a%20b//c?q=1%262&r=ü'),
      headers: {'Authorization': 'Bearer t', 'X-Mine': '1', 'Cookie': 'c=d'},
      body: 'hello',
    );
    expect(r.body, 'POST /api/a%20b//c?q=1%262&r=%C3%BC');
    expect(other.bodies.single, 'hello');
    final asked = other.asked.single.headers;
    expect(asked.value('authorization'), 'Bearer t');
    expect(asked.value('x-mine'), '1');
    expect(asked.value('cookie'), isNull);
    expect(asked.value('user-agent'), startsWith('Cadence/'));
    expect(asked.value('host'), '127.0.0.1:${other.port}');
    expect(r.headers['x-own'], 'yes');
    expect(r.headers['set-cookie'], isNull);
    expect(r.headers['access-control-allow-origin'], isNull);
    expect(r.headers['content-security-policy'], startsWith('sandbox'));
    expect((await way.get(Uri.parse('${other.base}/no'))).statusCode, 404);
  });

  test('plays parts of a file, with a sign-in by ticket', () async {
    final way = Through(net, await serve());
    await way.find();
    final ticket = await way.ticket({'Authorization': 'Bearer one'});
    final url = way.lead(Uri.parse('${other.base}/audio'), ticket: ticket);
    // As a browser would: by address alone.
    final r = await net.get(url, headers: {'Range': 'bytes=2-4'});
    expect((r.statusCode, r.body), (206, '234'));
    expect(other.asked.last.headers.value('range'), 'bytes=2-4');
    expect(other.asked.last.headers.value('authorization'), 'Bearer one');
    expect(await way.ticket({'Authorization': 'Bearer two'}, ticket), ticket);
    await net.get(url);
    expect(other.asked.last.headers.value('authorization'), 'Bearer two');
  });

  test('follows moves, and keeps sign-ins to their server', () async {
    final second = _Other();
    await second.start('${other.base}/feed.xml');
    addTearDown(second.stop);
    final s = CadenceServer(files: files, servers: [other.base, second.base]);
    open.add(s);
    final port = await s.start(0, on: InternetAddress.loopbackIPv4);
    final way = Through(net, Uri.parse('http://127.0.0.1:$port/'));
    await way.find();
    const signed = {'Authorization': 'Bearer t'};
    final near = await way.get(
      Uri.parse('${other.base}/moved'),
      headers: signed,
    );
    expect(near.body, 'GET /feed.xml?x=1');
    expect(near.headers['x-cadence-url'], '${other.base}/feed.xml?x=1');
    expect(other.asked.last.headers.value('authorization'), 'Bearer t');
    final far = await way.get(
      Uri.parse('${second.base}/moved'),
      headers: signed,
    );
    expect(far.body, 'GET /feed.xml');
    expect(other.asked.last.headers.value('authorization'), isNull);
    final round = await way.get(Uri.parse('${other.base}/circle'));
    expect(round.statusCode, 502);
    final sent = await way.post(Uri.parse('${other.base}/moved'), body: 'x');
    expect(sent.body, contains('has moved'));
  });

  test('keeps out of the network it stands in', () async {
    final way = Through(net, await serve(known: false));
    await way.find();
    final r = await way.get(Uri.parse('${other.base}/feed.xml'));
    expect(r.statusCode, 403);
    expect(r.body, contains('CADENCE_SERVERS'));
    expect(other.asked, isEmpty);
    for (final (address, private) in [
      ('10.1.2.3', true),
      ('100.64.0.1', true),
      ('100.128.0.1', false),
      ('127.0.0.1', true),
      ('169.254.169.254', true),
      ('172.16.0.1', true),
      ('172.32.0.1', false),
      ('192.168.1.1', true),
      ('8.8.8.8', false),
      ('0.0.0.0', true),
      ('::1', true),
      ('::ffff:192.168.1.1', true),
      ('::ffff:8.8.8.8', false),
      ('64:ff9b::a00:1', true),
      ('2002:c0a8:101::', true),
      ('fd00::1', true),
      ('fe80::1', true),
      ('2606:4700::1111', false),
    ]) {
      expect(
        CadenceServer.isPrivate(InternetAddress(address)),
        private,
        reason: address,
      );
    }
  });

  test('wants the key, and the password before it', () async {
    final home = await serve(password: 'sesame');
    String? kept;
    Through app() => Through(
      net,
      home,
      password: () async => kept,
      keep: (p) async => kept = p,
    );
    final way = app();
    await way.find();
    expect(way.way, Way.locked);
    await expectLater(way.get(Uri.parse(other.base)), throwsException);
    expect(await way.unlock('open'), isFalse);
    expect(await way.unlock('sesame'), isTrue);
    expect((await way.get(Uri.parse('${other.base}/feed'))).body, 'GET /feed');
    expect(kept, 'sesame');

    // The browser is opened anew.
    final later = app();
    await later.find();
    expect(later.way, Way.open);

    // The server is started anew, and has another key.
    await open.removeLast().stop();
    await serve(password: 'sesame', port: home.port);
    // The first one finds its old connection closed; browsers try again.
    await net.get(home).then((_) {}, onError: (Object _) {});
    expect(
      (await later.get(Uri.parse('${other.base}/feed'))).body,
      'GET /feed',
    );

    final guess = await net.get(
      home.resolve('through/abc/http/127.0.0.1%3A${other.port}/feed'),
    );
    expect(guess.statusCode, 403);
    // A form on another page can only send text.
    final form = await net.post(
      home.resolve('cadence.json'),
      body: '{"password":"sesame"}',
    );
    expect(form.statusCode, 405);
  });

  test('knows the names from when the app was called Canto', () async {
    expect(setting({'CANTO_PASSWORD': 'old'}, 'PASSWORD'), 'old');
    expect(
      setting({'CANTO_PASSWORD': 'old', 'CADENCE_PASSWORD': 'new'}, 'PASSWORD'),
      'new',
    );
    expect(setting({}, 'PASSWORD'), isNull);
    final home = await serve();
    final now = await net.get(home.resolve('cadence.json'));
    expect(now.body, contains('through'));
    expect((await net.get(home.resolve('canto.json'))).body, now.body);
  });

  test('goes straight where there is no such server', () async {
    final way = Through(net, Uri.parse('${other.base}/'));
    await way.find();
    expect(way.way, Way.straight);
    final url = Uri.parse('https://example.org/feed');
    expect(way.lead(url), url);
  });
}
