import 'dart:typed_data';

import 'package:cadence/app.dart';
import 'package:cadence/podcasts/ads/mp3.dart';
import 'package:cadence/podcasts/archive_rules.dart';
import 'package:cadence/podcasts/choices.dart';
import 'package:cadence/podcasts/effects.dart';
import 'package:cadence/podcasts/models.dart';
import 'package:cadence/player/player.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

final _now = DateTime(2026, 12, 23, 12);

Episode _e(String id, {int days = 0, double minutes = 30, String mime = ''}) =>
    Episode(
      id: id,
      show: 's',
      title: id,
      url: 'https://cdn.example/$id.mp3',
      published: _now.subtract(Duration(days: days)),
      duration: minutes * 60,
      mime: mime,
    );

/// A feed whose episodes are so many days old.
String _feed(String name, List<int> days) {
  final items = [
    for (final d in days)
      '<item><title>$name $d</title><guid>$name-$d</guid>'
          '<pubDate>${DateTime.now().subtract(Duration(days: d)).toIso8601String()}</pubDate>'
          '<itunes:duration>1800</itunes:duration>'
          '<description>Notes of $name $d</description>'
          '<enclosure url="https://cdn.example/$name-$d.mp3" type="audio/mpeg"/>'
          '</item>',
  ].join();
  return '<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">'
      '<channel><title>$name</title>$items</channel></rss>';
}

Future<(Services, FakeNet, FakeEngine)> _following(
  Map<String, List<int>> feeds,
) async {
  final net = FakeNet(), engine = FakeEngine();
  for (final f in feeds.keys) {
    net.on('GET', 'https://feeds.example/$f', (_, _) => _feed(f, feeds[f]!));
  }
  final app = servicesFor(net, engine: engine);
  await app.load();
  for (final f in feeds.keys) {
    await app.podcasts.follow(
      await app.podcasts.fromFeed('https://feeds.example/$f'),
    );
  }
  return (app, net, engine);
}

/// Frames of an MP3 at 64 kbps: loud ones, and quiet ones where told.
Uint8List _mp3(int frames, bool Function(int) quiet, {int reservoir = 0}) {
  final out = BytesBuilder();
  for (var i = 0; i < frames; i++) {
    // MPEG 1 layer III, 64 kbps, 44.1 kHz, mono, without a checksum.
    final f = Uint8List(208)..setAll(0, [0xff, 0xfb, 0x50, 0xc0]);
    void put(int bit, int n, int v) {
      for (var k = 0; k < n; k++) {
        if (v >> (n - 1 - k) & 1 == 0) continue;
        f[(bit + k) >> 3] |= 0x80 >> (bit + k & 7);
      }
    }

    put(32, 9, reservoir);
    for (final part in [32 + 18, 32 + 18 + 59]) {
      put(part, 12, 600);
      put(part + 12, 9, 60);
      put(part + 21, 8, quiet(i) ? 140 : 180);
      put(part + 34, 5, 13);
    }
    f[21] = i & 255;
    out.add(f);
  }
  return out.takeBytes();
}

int _gain(Uint8List file, int frame, int part) {
  final m = Mp3Scanner.scan(file)!;
  final bit = (m.offsets[frame] + 4) * 8 + 18 + part * 59 + 21;
  var v = 0;
  for (var k = 0; k < 8; k++) {
    v = v << 1 | file[(bit + k) >> 3] >> (7 - (bit + k & 7)) & 1;
  }
  return v;
}

void main() {
  test('new releases, and what was begun', () async {
    final (app, _, _) = await _following({
      'One': [1, 5, 20],
      'Two': [2, 13, 15],
    });
    final pods = app.podcasts;
    List<String> names(List<Episode> l) => [for (final e in l) e.title];
    expect(names(pods.fresh), ['One 1', 'Two 2', 'One 5', 'Two 13']);
    expect(pods.begun, isEmpty);
    final all = {
      for (final s in pods.shows)
        for (final e in pods.shown(s.id)) e.title: e,
    };
    pods
      ..savePlace(all['One 20']!, 60)
      ..savePlace(all['Two 2']!, 60)
      ..setPlayed(all['One 1']!, true)
      ..archive([all['One 5']!], true);
    expect(names(pods.fresh), ['Two 2', 'Two 13']);
    expect(names(pods.begun), ['Two 2', 'One 20']);
    expect(names(pods.listOf('begun')), names(pods.begun));
    // What an earlier version was playing from.
    expect(pods.listOf('playlist:1234'), isEmpty);
  });

  group('putting away', () {
    List<String> out(
      ArchiveRules r,
      List<Episode> list, {
      Map<String, EpisodeState> states = const {},
      Set<String> busy = const {},
    }) => [
      for (final e in r.outdated(
        list,
        (id) => states[id] ?? const EpisodeState(),
        busy.contains,
        _now,
      ))
        e.id,
    ];
    test('played ones after a while', () {
      const r = ArchiveRules(played: AfterPlayed.day, inactive: Inactive.never);
      expect(
        out(
          r,
          [_e('a'), _e('b'), _e('c'), _e('d')],
          states: {
            'a': EpisodeState(
              played: true,
              heardAt: _now.subtract(const Duration(hours: 25)),
            ),
            'b': EpisodeState(
              played: true,
              heardAt: _now.subtract(const Duration(hours: 23)),
            ),
            'c': EpisodeState(
              played: true,
              starred: true,
              heardAt: _now.subtract(const Duration(days: 9)),
            ),
          },
        ),
        ['a'],
      );
    });
    test('forgotten ones, but not those in line', () {
      const r = ArchiveRules(
        played: AfterPlayed.never,
        inactive: Inactive.week,
      );
      expect(
        out(
          r,
          [_e('a', days: 8), _e('b', days: 8), _e('c', days: 3)],
          busy: {'b'},
        ),
        ['a'],
      );
      expect(
        out(
          r,
          [_e('a', days: 8)],
          states: {
            'a': EpisodeState(
              touchedAt: _now.subtract(const Duration(days: 1)),
            ),
          },
        ),
        isEmpty,
        reason: 'taken back out yesterday',
      );
    });
    test('all but the newest few', () {
      const r = ArchiveRules(
        played: AfterPlayed.never,
        inactive: Inactive.never,
        limit: 2,
      );
      expect(out(r, [_e('a'), _e('b', days: 1), _e('c', days: 2)]), ['c']);
    });
  });

  group('new episodes', () {
    test('join Up Next and are told of, older ones are not', () async {
      final days = [5, 12];
      final (app, _, _) = await _following({'One': days});
      final pods = app.podcasts, s = pods.shows.single;
      final told = <String>[];
      app.settings.notify = true;
      pods
        ..onNew = ((l) => told.addAll([for (final (_, e) in l) e.title]))
        ..choose(s.id, Pref.queue, true)
        ..choose(s.id, Pref.notify, true);
      days
        ..insert(0, 0)
        ..add(90);
      await pods.refresh();
      expect(pods.upNext.map((e) => e.title), ['One 0']);
      expect(told, ['One 0']);
      expect(pods.badge(s), 4);
    });
    test('go to either end of the line, and any may follow', () async {
      final (app, _, _) = await _following({
        'One': [1, 2, 3, 4],
      });
      final pods = app.podcasts;
      final list = pods.pageNow(pods.shows.single.id)!.episodes;
      List<int> line() => [for (final e in pods.upNext) list.indexOf(e)];
      pods.setLine(list);
      pods.toEnd([list[3], list[1]], top: true);
      expect(line(), [1, 3, 0, 2], reason: 'in the order they had');
      pods.nowPlaying = list[1].id;
      pods.toEnd([list[2]], top: true);
      expect(line(), [1, 2, 3, 0], reason: 'behind what plays');
      pods.toEnd([list[1], list[2]], top: false);
      expect(line(), [1, 3, 0, 2], reason: 'what plays stays');
      expect(pods.nextAfter(list[1]), list[3]);
      app.settings.shuffles = true;
      final some = {
        for (var i = 0; i < 200; i++) list.indexOf(pods.nextAfter(list[1])!),
      };
      expect(some, {3, 0, 2});
      expect(line(), [1, 3, 0, 2], reason: 'the order stays');
      pods.setLine([list[1]]);
      expect(pods.nextAfter(list[1]), isNull);
    });
    test('come from the page when nothing changed', () async {
      final (app, net, _) = await _following({
        'One': [1],
      });
      final before = net.requests.length;
      await app.podcasts.refresh();
      expect(net.requests.length, before + 1);
      final e = app.podcasts.pageNow(app.podcasts.shows.single.id)!.episodes;
      expect(e.single.notes, isEmpty, reason: 'notes stay on the disk');
      expect((await app.podcasts.full(e.single)).notes, 'Notes of One 1');
    });
  });

  group('playing', () {
    test(
      'puts what comes next at the top, or right behind what plays',
      () async {
        final (app, _, _) = await _following({
          'One': [1, 2, 3, 4],
        });
        final pods = app.podcasts;
        final all = pods.known(pods.shows.single.id);
        List<String> line() => [for (final e in pods.upNext) e.id];
        pods
          ..queue(all[0], 'last')
          ..queue(all[1], 'next');
        expect(line(), [all[1].id, all[0].id], reason: 'nothing plays');
        await app.player.playEpisode(all[1]);
        pods.queue(all[2], 'next');
        expect(line(), [all[1].id, all[2].id, all[0].id]);
        pods.queueAll([all[3], all[0]], 'next');
        expect(line(), [all[1].id, all[3].id, all[0].id, all[2].id]);
        await app.player.close();
      },
    );

    test('goes on with Up Next, then with the list it came from', () async {
      final (app, _, engine) = await _following({
        'One': [1, 2, 3],
        'Two': [4],
      });
      final pods = app.podcasts, p = app.player;
      final [one, two] = pods.shows;
      final first = pods.pageNow(one.id)!.episodes.last;
      pods.choose(one.id, Pref.order, EpisodeOrder.oldest.index);
      final other = pods.pageNow(two.id)!.episodes.single;
      await p.playEpisode(first, from: 'show:${one.id}');
      pods.queue(other, 'last');
      expect(p.now!.title, 'One 3');
      Future<void> finish() async {
        engine
          ..ended = true
          ..changed();
        await pumpEventQueue();
      }

      await finish();
      expect(p.now!.title, 'Two 4');
      expect(pods.state(first.id).played, true);
      expect(pods.state(first.id).archived, true);
      await finish();
      expect(p.now!.title, 'One 2', reason: 'the rest of the show follows');
      p.setSleep(const SleepTimer.episodes(1));
      await finish();
      expect(p.now, null, reason: 'asleep at the end of the episode');
    });

    test('passes over the start, the end and unwanted chapters', () async {
      final (app, _, engine) = await _following({
        'One': [1, 2],
      });
      final pods = app.podcasts, p = app.player, s = pods.shows.single;
      final [e, _] = pods.pageNow(s.id)!.episodes;
      pods
        ..choose(s.id, Pref.first, 45)
        ..choose(s.id, Pref.last, 60);
      await p.playEpisode(e);
      expect(engine.position, 45);
      engine.position = 1739;
      p.tick();
      expect(p.now!.id, e.id);
      engine.position = 1741;
      p.tick();
      await pumpEventQueue();
      expect(p.now, null);
      expect(pods.state(e.id).played, true);
    });

    test('takes its speed from the show or from everyone', () async {
      final (app, _, engine) = await _following({
        'One': [1],
      });
      final pods = app.podcasts, p = app.player, s = pods.shows.single;
      await p.playEpisode(pods.pageNow(s.id)!.episodes.single);
      p.setSpeed(1.4);
      expect(engine.speed, 1.4);
      expect(app.settings.usualSpeed(podcast: true), 1.4);
      pods
        ..choose(s.id, Pref.speed, 2.0)
        ..choose(s.id, Pref.ownEffects, true);
      expect(engine.speed, 2);
      p.setSpeed(1.8);
      expect(app.settings.usualSpeed(podcast: true), 1.4);
      expect(pods.prefs(s.id).speed, 1.8);
    });

    test('follows another device while it waits', () async {
      final (app, _, engine) = await _following({
        'One': [1],
      });
      final e = app.podcasts.pageNow(app.podcasts.shows.single.id)!.episodes;
      await app.player.playEpisode(e.single);
      app.podcasts.onMoved!(e.single.id, 700);
      expect(engine.position, 0, reason: 'it plays, and knows better');
      await app.player.pause();
      app.podcasts.onMoved!(e.single.id, 700);
      expect(engine.position, 700);
    });
  });

  group('trimming silence', () {
    // Quiet from frame 200 to 300, 2.6 seconds.
    final file = _mp3(500, (i) => i >= 200 && i < 300, reservoir: 200);
    test('leaves pauses out and tells where', () {
      final r = applyEffects(file, Trim.medium, false)!;
      expect(r.cuts.length, 1);
      final (from, to) = r.cuts.single;
      expect(from, closeTo(5.38, .15));
      expect(to, closeTo(7.68, .15));
      final m = Mp3Scanner.scan(r.bytes)!;
      expect(m.info, 1);
      expect(m.duration, closeTo(500 / m.perSecond - (to - from), .001));
    });
    test('silences the frames whose sound was cut away', () {
      final r = applyEffects(file, Trim.medium, false)!;
      final m = Mp3Scanner.scan(r.bytes)!;
      final cut = 1 + (r.cuts.single.$1 * m.perSecond).round();
      expect(_gain(r.bytes, cut - 1, 0), 140);
      expect(_gain(r.bytes, cut, 0), 0, reason: 'needs 200 bytes, has none');
      expect(_gain(r.bytes, cut + 1, 0), 0, reason: 'has 187');
      expect(_gain(r.bytes, cut + 2, 0), 140);
    });
    test('raises the volume of speech, not of pauses', () {
      final r = applyEffects(file, Trim.off, true)!;
      expect(r.cuts, isEmpty);
      expect(_gain(r.bytes, 150, 1), greaterThan(180));
      expect(_gain(r.bytes, 260, 1), lessThan(144));
    });
    test('leaves other files alone', () {
      expect(applyEffects(Uint8List(5000), Trim.most, true), null);
      expect(applyEffects(file, Trim.off, false), null);
    });
    test('times are the same both ways', () {
      final t = Timeline(const [(10, 14), (20, 21)]);
      for (final (whole, short) in const [
        (0.0, 0.0), (9.0, 9.0), (14.0, 10.0), (19.0, 15.0), (30.0, 25.0), //
      ]) {
        expect(t.toTrimmed(whole), closeTo(short, 1e-9));
        expect(t.toOriginal(short + 1e-6), closeTo(whole, 1e-3));
      }
      expect(t.toTrimmed(12), 10, reason: 'inside of what was cut');
      expect(t.gone, 5);
    });
  });
}
