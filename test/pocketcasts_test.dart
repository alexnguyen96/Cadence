import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/app.dart';
import 'package:cadence/data/storage.dart';
import 'package:cadence/main.dart';
import 'package:cadence/podcasts/choices.dart';
import 'package:cadence/podcasts/models.dart';
import 'package:cadence/podcasts/proto.dart';
import 'package:cadence/ui/podcasts_page.dart';
import 'package:cadence/ui/servers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fakes.dart';
import 'screens.dart' show settle;

String uuid(int n) =>
    '00000000-0000-4000-8000-${n.toRadixString(16).padLeft(12, '0')}';

/// A Pocket Casts that keeps one account, spoken to in its own messages.
class FakePocketCasts {
  FakePocketCasts(FakeNet net) {
    PbIn read(http.Request r) => PbIn(r.bodyBytes);
    const api = 'https://api.pocketcasts.com';
    net
      ..on('POST', '$api/user/login_pocket_casts', (r, _) {
        final j = jsonDecode(r.body) as Map;
        if (j['password'] != 'right') {
          return http.Response('{"errorMessage":"Wrong password"}', 401);
        }
        return {
          'accessToken': 'token',
          'refreshToken': 'again',
          'expiresIn': 3600,
        };
      })
      ..on('GET', '$api/subscription/status', (_, _) {
        return (Pb()
              ..number(1, paid ? 1 : 0)
              ..text(14, paid ? 'Plus' : ''))
            .bytes;
      })
      ..on(
        'POST',
        '$api/user/last_sync_at',
        (_, _) => (Pb()..number(2, clock)).bytes,
      )
      ..on('POST', '$api/user/podcast/list', (_, _) {
        final out = Pb();
        for (final s in shows.entries) {
          out.message(
            1,
            Pb()
              ..text(1, s.key)
              ..number(3, 30)
              ..text(4, s.value)
              ..text(10, episodes[s.key]!.first)
              ..value(14, folder == null ? null : uuid(900))
              ..message(17, Pb()..message(6, Pb()..value(1, 1.5))),
          );
        }
        if (folder != null) {
          out.message(
            2,
            Pb()
              ..text(1, uuid(900))
              ..text(2, folder!),
          );
        }
        return out.bytes;
      })
      ..on('POST', '$api/user/podcast/episodes', (r, _) {
        final show = read(r).text(3), out = Pb();
        for (final e in episodes[show]!) {
          final s = states[e];
          if (s == null) continue;
          out.message(
            1,
            Pb()
              ..text(1, e)
              ..number(2, s.$1)
              ..number(3, s.$2),
          );
        }
        return out.bytes;
      })
      ..on('POST', '$api/user/sync/update', (r, _) {
        final m = read(r);
        since.add(m.number(2));
        for (final x in m.messages(5)) {
          records.add(x);
          if (x.message(2) case final e?) {
            states[e.text(1)] = (
              e.maybeNumber(7) ?? states[e.text(1)]?.$1 ?? 1,
              e.maybeNumber(9) ?? states[e.text(1)]?.$2 ?? 0,
            );
          }
        }
        final out = Pb()..number(1, ++clock);
        for (final n in news) {
          out.message(2, n);
        }
        news.clear();
        return out.bytes;
      })
      ..on('POST', '$api/up_next/sync', (r, _) {
        final m = read(r).message(4)!;
        lineStamps.add(m.number(1));
        for (final c in m.messages(2)) {
          final id = c.text(1);
          lineChanges.add(c.number(2));
          switch (c.number(2)) {
            case 1:
              line = [id, ...line.where((x) => x != id)];
            case 2:
              line = [line.first, id, ...line.skip(1).where((x) => x != id)];
            case 3:
              line = [...line.where((x) => x != id), id];
            case 4:
              line.remove(id);
            case 5:
              line = [for (final e in c.messages(7)) e.text(1)];
          }
        }
        final out = Pb()..number(1, ++clock);
        for (final e in line) {
          out.message(
            4,
            Pb()
              ..text(1, 'Episode')
              ..text(2, 'https://cdn.example/$e.mp3')
              ..text(3, showOf(e))
              ..text(4, e)
              ..time(5, 1000000),
          );
        }
        return out.bytes;
      })
      ..on('POST', '$api/history/sync', (r, _) {
        history.addAll(read(r).messages(3));
        return (Pb()..number(1, ++clock)).bytes;
      })
      ..on('POST', '$api/user/named_settings/update', (r, _) {
        settings.add(read(r).message(3) ?? PbIn(Uint8List(0)));
        return Pb().bytes;
      })
      ..on(
        'GET',
        'https://podcast-api.pocketcasts.com/podcast/full/(.+)',
        (_, m) => {
          'podcast': {
            'uuid': m[1],
            'title': shows[m[1]] ?? 'Unfollowed',
            'author': 'Somebody',
            'episodes': [
              for (final (i, e) in (episodes[m[1]] ?? const []).indexed)
                {
                  'uuid': e,
                  'title': 'Episode $e',
                  'url': 'https://cdn.example/$e.mp3',
                  'duration': 1800,
                  'file_type': 'audio/mpeg',
                  'published': DateTime.now()
                      .toUtc()
                      .subtract(Duration(days: i * 7 + 1))
                      .toIso8601String(),
                },
            ],
          },
        },
      );
  }

  bool paid = true;
  int clock = 5000;
  String? folder;
  final shows = {uuid(1): 'First', uuid(2): 'Second'};
  final episodes = {
    uuid(1): [uuid(11), uuid(12), uuid(13)],
    uuid(2): [uuid(21), uuid(22)],
    uuid(3): [uuid(31)],
  };
  final states = <String, (int, int)>{};
  final since = <int>[], records = <PbIn>[], news = <Pb>[];
  var line = <String>[];
  final lineStamps = <int>[], lineChanges = <int>[];
  final history = <PbIn>[], settings = <PbIn>[];

  String showOf(String e) =>
      episodes.entries.where((x) => x.value.contains(e)).first.key;
  List<PbIn> of(int kind) => [for (final r in records) ?r.message(kind)];
}

Future<(Services, FakePocketCasts, FakeNet)> signedIn([
  void Function(FakePocketCasts)? prepare,
  MemoryStorage? disk,
]) async {
  final net = FakeNet(), pc = FakePocketCasts(net);
  prepare?.call(pc);
  final app = servicesFor(net, disk: disk);
  await app.load();
  await app.podcasts.signIn(' me@example.com ', 'right');
  await pumpEventQueue(times: 200);
  while (app.podcasts.refreshing) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return (app, pc, net);
}

void main() {
  group('messages', () {
    test('numbers of every size come back', () {
      for (final n in [0, 1, 127, 128, 300, 1 << 31, 1766450000123, -1, -90]) {
        expect(PbIn((Pb()..value(1, n)).bytes).maybeNumber(1), n);
      }
    });
    test('nothing differs from zero', () {
      final m = PbIn(
        (Pb()
              ..value(1, false)
              ..value(2, null)
              ..value(3, 'é')
              ..value(4, 1.25)
              ..time(5, 1766450000123))
            .bytes,
      );
      expect(m.maybeFlag(1), false);
      expect(m.maybeFlag(2), null);
      expect(m.maybeText(3), 'é');
      expect(m.maybeDecimal(4), 1.25);
      expect(m.time(5), 1766450000123);
    });
    test('reads what others wrote', () {
      // From the format's own documentation: 150 in field 1, "testing" in 2.
      final m = PbIn(
        Uint8List.fromList([
          0x08, 0x96, 0x01, 0x12, 0x07, //
          0x74, 0x65, 0x73, 0x74, 0x69, 0x6e, 0x67,
        ]),
      );
      expect(m.number(1), 150);
      expect(m.text(2), 'testing');
      expect(
        () => PbIn(Uint8List.fromList([0x12, 0x07, 0x74])),
        throwsFormatException,
      );
    });
  });

  test('the first sync brings the account', () async {
    final (app, pc, _) = await signedIn((pc) {
      pc
        ..folder = 'Mornings'
        ..states[uuid(12)] = (2, 600)
        ..states[uuid(21)] = (3, 0)
        ..line = [uuid(12), uuid(31)];
    });
    final pods = app.podcasts;
    expect(pods.account, 'me@example.com');
    expect(pods.shows.map((s) => s.title), ['First', 'Second']);
    expect(pods.folders.single.name, 'Mornings');
    expect(pods.showsIn(pods.folders.single).length, 2);
    expect(pods.prefs(uuid(1)).first, 30);
    expect(pods.prefs(uuid(1)).speed, 1.5);
    expect(pods.state(uuid(12)).seconds, 600);
    expect(pods.state(uuid(21)).played, true);
    expect(pods.upNext.map((e) => e.id), [uuid(12), uuid(31)]);
    // An episode of a show that is not followed still gets its show.
    expect(pods.show(uuid(3))?.title, 'Unfollowed');
    // The first exchange starts where the server said it was.
    expect(pc.since.first, 5000);
    // The account's playlists and bookmarks are left alone.
    expect(pc.of(3), isEmpty);
    expect(pc.of(6), isEmpty);
  });

  test('changes go there once, and new ones come back', () async {
    final (app, pc, _) = await signedIn();
    final pods = app.podcasts;
    pc.records.clear();
    final e = pods.episode(uuid(11))!;
    pods
      ..savePlace(e, 321.4)
      ..star(e, true)
      ..choose(uuid(2), Pref.trim, 2);
    await pods.sync();
    final sent = pc.of(2).single;
    expect(sent.text(1), uuid(11));
    expect(sent.text(2), uuid(1));
    expect(sent.maybeNumber(7), 2);
    expect(sent.maybeNumber(9), 321);
    expect(sent.maybeNumber(5), 1800);
    expect(sent.maybeFlag(11), true);
    expect(sent.maybeFlag(3), null, reason: 'the archive was not touched');
    final show = pc.of(1).single;
    expect(show.text(1), uuid(2));
    expect(show.message(10)!.message(7)!.maybeNumber(1), 2);

    pc.records.clear();
    pc.news.add(
      Pb()..message(
        2,
        Pb()
          ..text(1, uuid(11))
          ..text(2, uuid(1))
          ..value(7, 2)
          ..value(9, 900)
          ..value(11, false),
      ),
    );
    await pods.sync();
    expect(pc.records, isEmpty, reason: 'nothing changed here since');
    expect(pods.state(uuid(11)).seconds, 900);
    expect(pods.state(uuid(11)).starred, false);
    expect(pc.since.last, greaterThan(pc.since.first));
  });

  test('a change made while syncing wins and goes along next', () async {
    final (app, pc, net) = await signedIn();
    final pods = app.podcasts, e = pods.episode(uuid(11))!;
    pc.news.add(
      Pb()..message(
        2,
        Pb()
          ..text(1, uuid(11))
          ..text(2, uuid(1))
          ..value(9, 100),
      ),
    );
    final before = net.to('POST', '/user/sync/update').length;
    final syncing = pods.sync();
    while (net.to('POST', '/user/sync/update').length == before) {
      await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
    pods.savePlace(e, 500);
    await syncing;
    expect(pods.state(uuid(11)).seconds, 500);
    pc.records.clear();
    await pods.sync();
    expect(pc.of(2).single.maybeNumber(9), 500);
  });

  test('Up Next goes both ways and keeps what only Cadence knows', () async {
    final (app, pc, net) = await signedIn((pc) => pc.line = [uuid(11)]);
    final pods = app.podcasts;
    net.on(
      'GET',
      'https://feeds.example/private',
      (_, _) => '''<rss><channel><title>Private</title><item><title>P1</title>
          <enclosure url="https://feeds.example/p1.mp3"/></item></channel></rss>''',
    );
    net.on(
      'POST',
      'https://api.pocketcasts.com/discover/search',
      (_, _) => {'podcasts': <Object>[]},
    );
    final private = await pods.fromFeed('https://feeds.example/private');
    await pods.follow(private);
    final p1 = pods.pageNow(private.id)!.episodes.single;
    // Right behind what plays.
    pods
      ..nowPlaying = uuid(11)
      ..queue(p1, 'next')
      ..queue(pods.episode(uuid(22))!, 'last');
    await pods.sync();
    expect(pc.line, [uuid(11), uuid(22)]);
    expect(pc.lineChanges, [3], reason: 'the private one stays here');
    expect(pods.upNext.map((e) => e.id), [uuid(11), p1.id, uuid(22)]);

    // Another device puts one in front.
    pc.line = [uuid(21), uuid(11), uuid(22)];
    await pods.sync();
    expect(pods.upNext.map((e) => e.id), [uuid(21), uuid(11), p1.id, uuid(22)]);
    // Moving tells of the whole line, without the private one.
    pods.move(0, 3);
    await pods.sync();
    expect(pc.lineChanges.last, 5);
    expect(pc.line, [uuid(11), uuid(22), uuid(21)]);
  });

  test('what waits here joins the line there at sign-in', () async {
    final net = FakeNet(), pc = FakePocketCasts(net)..line = [uuid(11)];
    final app = servicesFor(net);
    await app.load();
    final pods = app.podcasts;
    await pods.follow(
      Show(id: uuid(2), source: ShowSource.pocketcasts, title: 'Second'),
    );
    pods.queue(pods.episode(uuid(22))!, 'last');
    await pods.signIn('me@example.com', 'right');
    await pumpEventQueue(times: 200);
    await pods.sync();
    expect(pc.line, [uuid(11), uuid(22)]);
  });

  test(
    'following and unfollowing reach the account, and come from it',
    () async {
      final (app, pc, _) = await signedIn();
      final pods = app.podcasts;
      pc.records.clear();
      pods.unfollow(pods.show(uuid(1))!);
      pc.news.add(
        Pb()..message(
          1,
          Pb()
            ..text(1, uuid(3))
            ..value(3, true)
            ..value(6, 12),
        ),
      );
      await pods.sync();
      expect(pc.of(1).single.text(1), uuid(1));
      expect(pc.of(1).single.maybeFlag(2), true);
      expect(pc.of(1).single.maybeFlag(3), false);
      expect(pods.follows(uuid(3)), true);
      expect(pods.show(uuid(3))!.title, 'Unfollowed');
      expect(pods.prefs(uuid(3)).last, 12);
    },
  );

  test('folders wait for a subscription', () async {
    final (app, pc, _) = await signedIn((pc) => pc.paid = false);
    final pods = app.podcasts;
    pc.records.clear();
    pods.saveFolder(Folder(id: uuid(901), name: 'Evenings'), [uuid(1)]);
    await pods.sync();
    expect(pc.of(5), isEmpty);
    expect(pods.folders.single.name, 'Evenings');
    pc.paid = true;
    await pods.refresh();
    expect(pc.of(5).single.text(3), 'Evenings');
  });

  test('everything is there again after a restart, offline', () async {
    final disk = MemoryStorage();
    final (app, _, net) = await signedIn((pc) => pc.line = [uuid(11)], disk);
    final pods = app.podcasts;
    pods.savePlace(pods.episode(uuid(12))!, 77);
    net.offline = true;
    await app.flush();
    final next = servicesFor(net, disk: disk);
    await next.load();
    while (!next.podcasts.isReady) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(next.podcasts.shows.length, 2);
    expect(next.podcasts.state(uuid(12)).seconds, 77);
    expect(next.podcasts.state(uuid(12)).dirty.keys, contains('place'));
    expect(next.podcasts.upNext.single.id, uuid(11));
    expect(next.podcasts.begun.single.id, uuid(12));
  });

  test('a connection that died while the phone slept is no trouble', () async {
    final (app, _, net) = await signedIn();
    final pods = app.podcasts;
    net.requests.clear();
    net.drops = 2;
    await pods.syncSoon(now: true);
    expect(net.to('POST', '/user/sync/update').length, 3);
    expect(pods.problem, isNull);
    expect(Health.ofPocketCasts(pods), Health.on);
  });

  test('without Pocket Casts, the other feeds are still asked', () async {
    final (app, _, net) = await signedIn();
    final pods = app.podcasts;
    net.on(
      'POST',
      'https://api.pocketcasts.com/user/sync/update',
      (_, _) => http.Response('', 503),
    );
    net.requests.clear();
    await pods.refresh();
    expect(pods.unreachable, isTrue);
    expect(Health.ofPocketCasts(pods), Health.off);
    expect(net.to('GET', 'podcast-api.pocketcasts.com'), isNotEmpty);
    // Asked again by itself, it is only about the account.
    net.requests.clear();
    await pods.refresh(again: true);
    expect(net.to('GET', 'podcast-api.pocketcasts.com'), isEmpty);
    pods.rest();
  });

  testWidgets('a dot tells of Pocket Casts, and it mends itself', (t) async {
    final (app, _, net) = (await t.runAsync(signedIn))!;
    final pods = app.podcasts;
    await t.pumpWidget(CadenceApp(app, home: const PodcastsPage()));
    await settle(t);
    Finder sign(String label) => find.bySemanticsLabel('Servers, $label');
    expect(sign('connected'), findsOneWidget);

    net.offline = true;
    unawaited(pods.refresh());
    await t.pump(const Duration(seconds: 3));
    await settle(t);
    expect(sign('not connected'), findsOneWidget);
    expect(find.textContaining('cannot be reached'), findsNothing);
    await t.tap(sign('not connected'));
    await settle(t);
    expect(find.textContaining('Cadence keeps trying'), findsOneWidget);
    expect(find.text('Try Again'), findsOneWidget);

    // Nobody does anything, and it is there again.
    net.offline = false;
    await t.pump(const Duration(minutes: 1));
    await settle(t);
    expect(sign('connected'), findsOneWidget);
    expect(pods.problem, isNull);

    // Nothing is tried while Cadence is in the background, and at once after.
    net.offline = true;
    unawaited(pods.syncSoon(now: true));
    await t.pump(const Duration(seconds: 3));
    pods.rest();
    app.covers.rest();
    net.requests.clear();
    await t.pump(const Duration(minutes: 5));
    expect(net.requests, isEmpty);
    net.offline = false;
    pods.tryAgain();
    await settle(t);
    expect(sign('connected'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 5));
  });

  test('a wrong password says so', () async {
    final net = FakeNet();
    FakePocketCasts(net);
    final app = servicesFor(net);
    await app.load();
    await expectLater(
      app.podcasts.signIn('me@example.com', 'wrong'),
      throwsA(isA<Exception>().having((e) => '$e', 'text', 'Wrong password')),
    );
  });
}
