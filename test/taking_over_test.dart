import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/app.dart';
import 'package:cadence/data/downloads.dart';
import 'package:cadence/data/files.dart';
import 'package:cadence/podcasts/ads/mp3.dart';
import 'package:cadence/podcasts/choices.dart';
import 'package:cadence/podcasts/models.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

Uint8List file(String name) => File('test/data/$name.mp3').readAsBytesSync();

/// The episode with [ad] after its frame [at]: its bytes, and when the ad is.
(Uint8List, double, double) copyWith(String ad, int at) {
  final c = file('content'), cs = Mp3Scanner.scan(c)!;
  final a = file(ad), s = Mp3Scanner.scan(a)!;
  final whole =
      (BytesBuilder()
            ..add(c.sublist(0, cs.offsets[at]))
            ..add(Uint8List.sublistView(a, s.offsets[s.info]))
            ..add(c.sublist(cs.offsets[at])))
          .takeBytes();
  final w = Mp3Scanner.scan(whole)!;
  return (whole, w.at(at), w.at(at + s.length - s.info));
}

Future<void> until(bool Function() done) async {
  for (var i = 0; i < 1000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}

void main() {
  late Services app;
  late FakeEngine engine;
  late double from, to, length;
  late List<Uint8List> copies;
  late MemoryFiles files;
  Completer<void>? gate;
  var broken = false;
  final episode = Episode(
    id: 'e1',
    show: 'other',
    title: 'With ads',
    url: 'https://host.example/e1.mp3',
    mime: 'audio/mpeg',
    published: DateTime(2026),
  );

  setUp(() async {
    final (a, f, t) = copyWith('ad1', 150);
    final (b, _, _) = copyWith('ad2', 150);
    (from, to, copies) = (f, t, [a, b]);
    length = Mp3Scanner.scan(a)!.duration;
    gate = null;
    broken = false;
    engine = FakeEngine();
    files = MemoryFiles();
    app = servicesFor(
      FakeNet(),
      engine: engine,
      files: files,
      through: MockClient((r) async {
        if (r.url.host != 'host.example') return http.Response('', 404);
        final other = r.headers['User-Agent']!.contains('copy');
        if (!other) await gate?.future;
        if (broken) return http.Response('', 500);
        final range = r.headers['Range'] != null;
        final all = copies[other ? 1 : 0];
        return http.Response.bytes(
          range ? all.sublist(0, 1) : all,
          range ? 206 : 200,
          headers: {
            'content-type': 'audio/mpeg',
            if (range) 'content-range': 'bytes 0-0/${all.length}',
          },
        );
      }),
    );
    await app.load();
  });
  tearDown(() => app.player.close());

  test('a stream is only that, and nothing of it stays', () async {
    final p = app.player;
    await p.playEpisode(episode);
    await pumpEventQueue();
    expect(engine.urls, [episode.url]);
    expect(p.playing, isTrue);
    expect(p.skips, isEmpty);
    await p.close();
    expect(files.blobs, isEmpty);
    expect(app.downloads.keys, isEmpty);
    // It is said what to do about the ads, unless they may play.
    expect(app.podcasts.downloadLabel, 'Download to Skip Ads');
    app.settings.pass(Piece.ad, Passing.play);
    expect(app.podcasts.downloadLabel, 'Download');
  });

  test('once downloaded, it goes on in the file, without its ads', () async {
    final p = app.player;
    await p.playEpisode(episode);
    engine
      ..duration = length
      ..position = 1.5;
    p.tick();
    await app.podcasts.download(episode);
    await until(() => engine.urls.single != episode.url);
    await until(() => p.skips.isNotEmpty);
    expect(engine.position, 1.5);
    expect(p.playing, isTrue);
    expect(p.duration, closeTo(length, .1));
    final ad = p.skips.single;
    expect(ad.piece, Piece.ad);
    expect(ad.from, closeTo(from, .1));
    engine.position = from + .1;
    p.tick();
    await pumpEventQueue();
    expect(engine.position, closeTo(to, .1));
    expect(p.skipped.value, isNotNull);
  });

  test(
    'after longer ads, a little is heard again and nothing missed',
    () async {
      final p = app.player;
      await p.playEpisode(episode);
      engine
        ..duration = length + 2
        ..position = 3;
      p.tick();
      await p.pause();
      await app.podcasts.download(episode);
      await until(() => engine.urls.single != episode.url);
      expect(engine.position, closeTo(1, .1));
      expect(p.playing, isFalse);
    },
  );

  test('a stream that breaks off is asked for again, once', () async {
    final p = app.player;
    await p.playEpisode(episode);
    engine.position = 1.5;
    p.tick();
    engine
      ..position = 0
      ..urls = []
      ..fail('No.');
    await until(() => engine.urls.isNotEmpty);
    await pumpEventQueue();
    expect(engine.position, 1.5);
    expect(p.problem, isNull);
    expect(p.loading, isFalse);
    // After that it says so, and keeps the place for the next try.
    engine
      ..position = 0
      ..fail('No.');
    await pumpEventQueue();
    p.tick();
    expect(p.problem, 'No.');
    expect(p.loading, isFalse);
    expect(p.position.value, 1.5);
    await p.pause();
    await p.play();
    expect(p.problem, isNull);
    expect(p.playing, isTrue);
    expect(engine.position, 1.5);
  });

  test('while its file is on the way, it waits for that', () async {
    final p = app.player;
    await p.playEpisode(episode);
    engine.position = 1.5;
    p.tick();
    gate = Completer();
    final kept = app.podcasts.download(episode);
    await pumpEventQueue();
    for (var i = 0; i < 2; i++) {
      engine
        ..position = 0
        ..fail('No.');
      await pumpEventQueue();
    }
    expect(p.problem, isNull);
    expect(p.loading, isTrue);
    expect(app.podcasts.isComing('e1'), isTrue);
    await p.seek(2);
    gate!.complete();
    expect(await kept, isTrue);
    await until(() => !p.loading);
    expect(engine.urls.single, isNot(episode.url));
    expect(engine.position, 2);
    expect(p.playing, isTrue);
    expect(p.problem, isNull);
  });

  test('if that does not come either, it says so', () async {
    final p = app.player;
    await p.playEpisode(episode);
    gate = Completer();
    final kept = app.podcasts.download(episode);
    await pumpEventQueue();
    for (var i = 0; i < 2; i++) {
      engine.fail('No.');
      await pumpEventQueue();
    }
    expect(p.problem, isNull);
    broken = true;
    gate!.complete();
    expect(await kept, isFalse);
    await pumpEventQueue();
    expect(p.problem, isNotNull);
    expect(p.loading, isFalse);
  });

  test('what streams once left on the device goes', () async {
    files.blobs['streams/e9.mp3'] = Uint8List(10);
    app.downloads.replace('stream:e9', const Kept(['streams/e9.mp3'], 10));
    expect(app.downloads.size, 10);
    await app.finishDownloads();
    expect(files.blobs, isEmpty);
    expect(app.downloads.size, 0);
  });
}
