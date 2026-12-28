import 'dart:convert';

import 'package:cadence/app.dart';
import 'package:cadence/data/secrets.dart';
import 'package:cadence/podcasts/ads/check.dart';
import 'package:cadence/podcasts/ads/sources.dart';
import 'package:cadence/podcasts/choices.dart';
import 'package:cadence/podcasts/directory.dart';
import 'package:cadence/podcasts/models.dart';
import 'package:cadence/ui/theme.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;
import 'package:http/http.dart' as http;

import 'fakes.dart';

const _video = 'dQw4w9WgXcQ', _onSpotify = '4rOoJ6Egrf8K2IrywzwOMk';

/// What SponsorBlock answers for one id: segments of a kind, from and to.
void _marked(
  FakeNet net,
  String service,
  String id,
  double length,
  List<(String, double, double)> segments,
) {
  final hash = '${sha256.convert(utf8.encode(id))}'.substring(0, 4);
  net.on('GET', 'https://sponsor.ajay.app/api/skipSegments/$hash', (r, _) {
    if (r.url.queryParameters['service'] != service) {
      return http.Response('Not Found', 404);
    }
    return [
      {
        'videoID': 'somethingelse',
        'segments': [
          {
            'category': 'sponsor',
            'segment': [1, 200],
            'videoDuration': length,
          },
        ],
      },
      {
        'videoID': id,
        'segments': [
          for (final (kind, from, to) in segments)
            {
              'category': kind,
              'actionType': 'skip',
              'segment': [from, to],
              'videoDuration': length,
              'votes': 1,
              'locked': 0,
            },
          {
            'category': 'sponsor',
            'actionType': 'skip',
            'segment': [500, 600],
            'videoDuration': length,
            'votes': -2,
            'locked': 0,
          },
        ],
      },
    ];
  });
}

const _show = Show(id: 's', source: ShowSource.feed, title: 'The Long Way');

Episode _episode({String notes = '', String link = '', double length = 1800}) =>
    Episode(
      id: 'e',
      show: 's',
      title: 'Ep. 12: Maps of quiet places',
      url: 'https://cdn.example/e.mp3',
      published: DateTime.utc(2026, 5, 4, 8),
      duration: length,
      notes: notes,
      link: link,
    );

Future<List<(String, double, double)>> _heard(
  FakeNet net,
  Episode e, {
  double length = 1800,
  SecretStore? secrets,
}) async {
  final r = await AdChecker(
    net.client,
    servicesFor(net).files,
    servicesFor(net).library.storage,
    secrets,
  ).listen(_show, e, length);
  return [for (final s in r!.skips) (s.kind, s.from, s.to)];
}

void main() {
  group('sponsors of a stream', () {
    test('come from a video that the notes link to', () async {
      final net = FakeNet();
      _marked(net, 'YouTube', _video, 1801, [
        ('sponsor', 60, 120),
        ('sponsor', 110, 140),
        ('selfpromo', 300, 320),
        ('interaction', 400, 402),
        ('hook', 5, 20),
        ('music_offtopic', 700, 800),
      ]);
      final e = _episode(notes: 'Watch: https://youtu.be/$_video');
      expect(await _heard(net, e), [
        ('preview', 5, 20),
        ('sponsor', 60, 140),
        ('promo', 300, 320),
        ('reminder', 400, 402),
      ]);
      // Another cut of it is another matter, as is a stream full of ads.
      expect(await _heard(net, e, length: 1900), isEmpty);
      // Only the start of a hash was sent.
      expect(net.requests.where((r) => '${r.url}'.contains(_video)), isEmpty);
    });

    test('come from the video on the episode’s own page', () async {
      final net = FakeNet()
        ..on(
          'GET',
          'https://show.example/12',
          (_, _) =>
              '<a href="https://youtu.be/aaaaaaaaaaa">old</a> <iframe '
              'src="https://www.youtube.com/embed/$_video?rel=0"></iframe>',
        );
      _marked(net, 'YouTube', _video, 1800, [('sponsor', 60, 120)]);
      final e = _episode(link: 'https://show.example/12');
      expect(await _heard(net, e), [('sponsor', 60, 120)]);
    });

    test('are searched for with keys, and only with them', () async {
      final net = FakeNet()
        ..on('GET', 'https://www.googleapis.com/youtube/v3/search', (r, _) {
          expect(r.url.queryParameters['key'], 'y');
          return {
            'items': [
              for (final (id, title, day) in [
                ('other', 'Ep. 11: Maps of quiet places', '2026-05-04'),
                ('late', 'Maps of quiet places', '2026-06-04'),
                (
                  _video,
                  'Maps of Quiet Places | The Long Way #12',
                  '2026-05-05',
                ),
              ])
                {
                  'id': {'videoId': id},
                  'snippet': {
                    'title': title,
                    'publishedAt': '${day}T09:00:00Z',
                  },
                },
            ],
          };
        })
        ..on('GET', 'https://www.googleapis.com/youtube/v3/videos', (r, _) {
          expect(r.url.queryParameters['id'], _video);
          return {
            'items': [
              {
                'id': _video,
                'contentDetails': {'duration': 'PT30M2S'},
              },
            ],
          };
        })
        ..on('POST', 'https://accounts.spotify.com/api/token', (r, _) {
          expect(
            r.headers['Authorization'],
            'Basic ${base64Encode(utf8.encode('i:s'))}',
          );
          return {'access_token': 't', 'expires_in': 3600};
        })
        ..on(
          'GET',
          'https://api.spotify.com/v1/search',
          (_, _) => {
            'shows': {
              'items': [
                null,
                {'id': 'wrong', 'name': 'Another One'},
                {'id': 'sh', 'name': 'The Long Way'},
              ],
            },
          },
        )
        ..on(
          'GET',
          'https://api.spotify.com/v1/shows/sh/episodes',
          (_, _) => {
            'items': [
              {
                'id': _onSpotify,
                'name': 'Ep. 12 - Maps of Quiet Places',
                'duration_ms': 1800500,
                'release_date': '2026-05-04',
              },
            ],
          },
        );
      // Old marks do not say how long the video was; the search does.
      _marked(net, 'YouTube', _video, 0, [('sponsor', 60, 120)]);
      _marked(net, 'Spotify', _onSpotify, 0, [('outro', 1700, 1790)]);
      expect(await _heard(net, _episode()), isEmpty);
      expect(net.to('GET', 'googleapis'), isEmpty);
      expect(net.to('POST', 'spotify'), isEmpty);
      final secrets = MemorySecrets();
      await const SearchKeys(
        youtube: 'y',
        spotify: 'i',
        secret: 's',
      ).write(secrets);
      expect(await _heard(net, _episode(), secrets: secrets), [
        ('sponsor', 60, 120),
        ('outro', 1700, 1790),
      ]);
    });
  });

  test('titles are alike, or of another number', () {
    expect(alike('Ep. 12: Maps', 'Maps, episode 12'), 1);
    expect(alike('Ep. 12: Maps', 'Maps, episode 13'), 0);
    expect(alike('Maps of quiet places', 'Loud rooms'), 0);
    expect(alike('', 'Loud rooms'), 0);
    expect(isoLength('PT1H2M3S'), 3723);
    expect(isoLength('PT45S'), 45);
    expect(isoLength('soon'), 0);
  });

  group('the player', () {
    late Services app;
    late FakeEngine engine;
    late Episode e;

    Future<void> start() async {
      final net = FakeNet();
      addPodcasts(net);
      // The feed counts 24:30 for the first episode.
      _marked(net, 'YouTube', _video, 1470, [
        ('sponsor', 60, 120),
        ('intro', 200, 210),
        ('filler', 300, 330),
      ]);
      engine = FakeEngine()..duration = 1470;
      app = servicesFor(net, engine: engine);
      await app.load();
      final show = (await app.podcasts.directory.search('night')).first;
      await app.podcasts.follow(show);
      await app.podcasts.refresh();
      e = app.podcasts.fresh
          .firstWhere((e) => e.duration == 1470)
          .copyWith(notes: 'https://youtu.be/$_video');
    }

    Future<void> listen() async {
      await app.player.playEpisode(e);
      for (var i = 0; i < 40 && app.podcasts.streamed.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    Future<void> at(double seconds) async {
      engine.position = seconds;
      app.player.tick();
      await Future<void>.delayed(Duration.zero);
    }

    tearDown(() => app.player.close());

    test('does with each kind what the settings say', () async {
      await start();
      app.settings
        ..pass(Piece.intro, Passing.ask)
        ..pass(Piece.filler, Passing.mark);
      await listen();
      final p = app.player;
      expect(p.shadesIn(0, 1470), hasLength(3));
      await at(65);
      expect(p.position.value, 120);
      expect(p.skipped.value?.piece, Piece.sponsor);
      // Taken back, it plays through.
      await p.hearSkipped();
      expect(p.position.value, 60);
      await at(70);
      expect(p.position.value, 70);

      await at(202);
      expect(p.position.value, 202);
      expect(p.offered.value?.piece, Piece.intro);
      await p.passOver();
      expect((p.position.value, p.offered.value), (210, null));

      await at(310);
      expect((p.position.value, p.offered.value), (310, null));
      app.settings.pass(Piece.filler, Passing.skip);
      await at(311);
      expect(p.position.value, 330);
      app.settings.pass(Piece.filler, Passing.play);
      expect(p.shadesIn(0, 1470), hasLength(2));
    });

    test('leaves short ones alone, and asks nobody when all is off', () async {
      await start();
      app.settings.shortest = 90;
      await listen();
      await at(65);
      expect(app.player.position.value, 65);
      await app.player.close();
      app.podcasts.streamed.clear();
      for (final p in Piece.values) {
        app.settings.pass(p, Passing.play);
      }
      expect(await app.podcasts.listen(e, 1470), isNull);
    });

    test('remembers where one was before a jump', () async {
      await start();
      await listen();
      final p = app.player;
      await at(500);
      await p.skip(30);
      expect(p.jumps, isEmpty);
      await p.seek(1200);
      await p.seek(1300);
      expect(p.jumps.single.$1, 530);
    });
  });

  test('old switches become choices', () async {
    final app = servicesFor(FakeNet());
    await app.load();
    final s = app.settings;
    expect(s.passing(Piece.ad), Passing.skip);
    expect(s.passing(Piece.sponsor), Passing.skip);
    expect(s.passing(Piece.promo), Passing.skip);
    expect(s.passing(Piece.intro), Passing.play);
  });

  test('a player in the colour of any cover can be read', () {
    for (var r = 0; r < 256; r += 51) {
      for (var g = 0; g < 256; g += 51) {
        for (var b = 0; b < 256; b += 51) {
          final cover = Color.fromARGB(255, r, g, b);
          final ground = readable(cover), ink = inkOn(ground);
          expect(contrast(ink, ground), greaterThanOrEqualTo(7));
          expect(
            contrast(quiet(ink, ground), ground),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    }
    // What can be read already stays as it is.
    expect(readable(const Color(0xff102040)), const Color(0xff102040));
  });

  test('a sharper picture is looked up by name', () async {
    final net = FakeNet()
      ..on(
        'GET',
        'https://itunes.apple.com/search',
        (_, _) => {
          'results': [
            for (final (t, by) in [
              ('The Long Way Home', 'Cadence Radio'),
              ('The Long Way', 'Someone Else'),
              ('The Long Way', 'Cadence Radio and Friends'),
            ])
              {
                'collectionName': t,
                'artistName': by,
                'feedUrl': 'https://feeds.example/${by.length}${t.length}',
                'artworkUrl600':
                    'https://is1-ssl.mzstatic.com/${by.length}/600x600bb.jpg',
              },
          ],
        },
      );
    final d = Directory(net.client);
    expect(
      await d.picture(
        const Show(
          id: 'p',
          source: ShowSource.pocketcasts,
          title: 'The Long Way',
          author: 'Cadence Radio',
        ),
      ),
      'https://is1-ssl.mzstatic.com/25/1200x1200bb.jpg',
    );
    expect(
      await d.picture(
        const Show(id: 'q', source: ShowSource.pocketcasts, title: 'Nowhere'),
      ),
      isNull,
    );
  });
}
