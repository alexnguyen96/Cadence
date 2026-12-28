import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:cadence/app.dart';
import 'package:cadence/data/files.dart';
import 'package:cadence/data/settings.dart';
import 'package:cadence/data/storage.dart';
import 'package:cadence/player/browse.dart';
import 'package:cadence/player/system.dart';
import 'package:cadence/podcasts/choices.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

String _feed(String name, int episodes) {
  final items = [
    for (var i = episodes; i > 0; i--)
      '<item><title>$name $i</title><guid>$name-$i</guid>'
          '<pubDate>${DateTime.now().subtract(Duration(hours: 200 - i)).toIso8601String()}</pubDate>'
          '<itunes:duration>1800</itunes:duration>'
          '<enclosure url="https://cdn.example/$name-$i.mp3" type="audio/mpeg"/>'
          '</item>',
  ].join();
  return '<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">'
      '<channel><title>$name</title>$items</channel></rss>';
}

/// Follows shows that have as many episodes as [counts] says at the time.
Future<Services> _start(
  FakeNet net,
  Map<String, int> counts, {
  MemoryStorage? disk,
  MemoryFiles? files,
  FakeDevice? device,
}) async {
  for (final name in counts.keys) {
    net.on(
      'GET',
      'https://feeds.example/$name',
      (_, _) => _feed(name, counts[name]!),
    );
  }
  final app = servicesFor(
    net,
    disk: disk,
    files: files,
    device: device ?? FakeDevice(),
  );
  await app.load();
  for (final name in counts.keys) {
    final s = await app.podcasts.fromFeed('https://feeds.example/$name');
    await app.podcasts.follow(s);
  }
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('notices', () {
    test('name one episode, and count several of a show', () async {
      final counts = {'One': 2, 'Two': 2}, device = FakeDevice();
      final app = await _start(FakeNet(), counts, device: device);
      final pods = app.podcasts;
      app.settings.notify = true;
      for (final s in pods.shows) {
        pods.choose(s.id, Pref.notify, true);
      }
      counts['One'] = 3;
      counts['Two'] = 5;
      await app.refresh();
      final [a, b] = device.notices..sort((a, b) => a.title.compareTo(b.title));
      expect((a.title, a.text), ('One', 'One 3'));
      final e = pods.episode(a.open.substring('episode:'.length));
      expect(e!.title, 'One 3');
      expect(b.title, 'Two: 3 new episodes');
      expect(b.text.split('\n'), hasLength(3));
      expect(pods.show(b.open.substring('show:'.length))!.title, 'Two');
    });
    test('are not sent when they are switched off', () async {
      final counts = {'One': 2}, device = FakeDevice();
      final app = await _start(FakeNet(), counts, device: device);
      app.podcasts.choose(app.podcasts.shows.single.id, Pref.notify, true);
      counts['One'] = 3;
      await app.refresh();
      expect(device.notices, isEmpty);
    });
  });

  group('downloads', () {
    test('go on after the app was closed', () async {
      final disk = MemoryStorage(), files = MemoryFiles(), net = FakeNet();
      final app = await _start(net, {'One': 2}, disk: disk, files: files);
      final e = app.podcasts.shown(app.podcasts.shows.single.id).first;
      // Closed while the server had not answered yet.
      net.on('GET', r'https://cdn\.example/.*', (_, _) => throw StateError(''));
      final slow = app.podcasts.download(e);
      await app.podcasts.flush();
      await app.downloads.flush();
      await slow;

      net.on('GET', r'https://cdn\.example/.*', (_, _) => Uint8List(4000));
      final again = servicesFor(net, disk: disk, files: files);
      await again.load();
      expect(again.downloads.interrupted, {'episode:${e.id}'});
      await again.finishDownloads();
      await again.podcasts.download(e);
      expect(again.podcasts.isDownloaded(e.id), isTrue);
      expect(again.downloads.unfinished, isEmpty);
    });
    test('wait for Wi-Fi, and forget what is gone', () async {
      final disk = MemoryStorage(), net = FakeNet(), device = FakeDevice();
      final app = await _start(net, {'One': 2}, disk: disk);
      final e = app.podcasts.shown(app.podcasts.shows.single.id).first;
      app.podcasts.queue(e, 'last');
      await app.podcasts.flush();
      await disk.write(
        'downloads-pending',
        '["episode:${e.id}","episode:gone"]',
      );

      net.on('GET', r'https://cdn\.example/.*', (_, _) => Uint8List(4000));
      final again = servicesFor(net, disk: disk, device: device);
      await again.load();
      device.metered = true;
      await again.finishDownloads();
      expect(again.downloads.interrupted, {'episode:${e.id}'});
      device.metered = false;
      await again.finishDownloads();
      expect(again.downloads.interrupted, isEmpty);
      expect(await again.podcasts.download(e), isTrue);
    });
  });

  group('cars', () {
    test('browse shows and start an episode', () async {
      final app = await _start(FakeNet(), {'One': 3, 'Two': 1});
      final car = Browser(app.player);
      expect(car.children(AudioService.browsableRootId).map((i) => i.title), [
        'Up Next',
        'Podcasts',
        'Audiobooks',
        'Downloads',
      ]);
      final show = car.children('podcasts').firstWhere((i) => i.title == 'One');
      expect(show.playable, isFalse);
      final list = car.children(show.id);
      expect(list.map((i) => i.title), ['One 3', 'One 2', 'One 1']);
      await car.play(list[1].id);
      expect(app.player.now?.title, 'One 2');
      expect(car.children('line').first.title, 'One 2');
    });
    test('find what was said', () async {
      final app = await _start(FakeNet(), {'One': 3, 'Two': 1});
      final car = Browser(app.player);
      await car.playWords('two');
      expect(app.player.now?.title, 'Two 1');
      await car.playWords('one 2');
      expect(app.player.now?.title, 'One 2');
      await app.player.pause();
      await car.playWords('');
      expect(app.player.playing, isTrue);
    });
  });

  test('what earlier versions counted is thrown away', () async {
    final disk = MemoryStorage()
      ..files['stats'] = '{"days":{"2026-12-23":{"a":60}},"totals":{}}';
    await servicesFor(FakeNet(), disk: disk).load();
    expect(disk.files, isNot(contains('stats')));
  });

  test('headphone presses do what was chosen', () async {
    final app = await _start(FakeNet(), {'One': 3});
    final p = app.player;
    final pressed = SystemControls(p, app.files, () async => null);
    final list = app.podcasts.shown(app.podcasts.shows.single.id);
    app.podcasts.queue(list[1], 'last');
    await p.playEpisode(list.first);
    await p.seek(100);
    await pressed.skipToNext();
    expect(p.position.value, 115);
    await pressed.skipToPrevious();
    expect(p.position.value, 100);
    app.settings.previousPress = Press.bookmark;
    await pressed.skipToPrevious();
    // Only books have bookmarks.
    expect(p.position.value, 100);
    app.settings.nextPress = Press.episode;
    await pressed.skipToNext();
    expect(p.now?.title, 'One 2');
  });
}
