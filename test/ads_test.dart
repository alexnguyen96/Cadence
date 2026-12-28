import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/data/files.dart';
import 'package:cadence/data/storage.dart';
import 'package:cadence/podcasts/ads/adfree.dart';
import 'package:cadence/podcasts/ads/check.dart';
import 'package:cadence/podcasts/ads/mp3.dart';
import 'package:cadence/podcasts/ads/sponsor.dart';
import 'package:cadence/podcasts/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Uint8List file(String name) => File('test/data/$name.mp3').readAsBytesSync();
Mp3Stream scan(Uint8List b) => Mp3Scanner.scan(b)!;

/// The episode as a server sends it: with [ad] between two of its frames and
/// [post] after the last. Also where they are, in frames.
(Uint8List, Span, Span) served(int at, String ad, [String post = '']) {
  final c = file('content'), cs = scan(c);
  Uint8List sound(String name) {
    final b = file(name), s = scan(b);
    return Uint8List.sublistView(b, s.offsets[s.info]);
  }

  int frames(String name) =>
      name.isEmpty ? 0 : scan(file(name)).length - scan(file(name)).info;
  final out = BytesBuilder()..add(c.sublist(0, cs.offsets[at]));
  if (ad.isNotEmpty) out.add(sound(ad));
  out.add(c.sublist(cs.offsets[at]));
  if (post.isNotEmpty) out.add(sound(post));
  final mid = Span(at, at + frames(ad));
  final end = cs.length + mid.length;
  return (out.takeBytes(), mid, Span(end, end + frames(post)));
}

bool covers(List<Cut> cuts, Span s) =>
    cuts.any((c) => c.from <= s.from && c.to >= s.to);
int total(List<Cut> cuts) => cuts.fold(0, (n, c) => n + c.length);

List<Cue> talk(double a, double b) => [
  for (var t = a; t < b; t += 6)
    Cue(t, t + 6 < b ? t + 6 : b, 'and that is what we talked about at $t'),
];
List<Cue> read(double a, double n, String brand) => [
  Cue(a, a + 6, "Today's episode is sponsored by $brand. You probably know it"),
  Cue(a + 6, a + n - 6, 'it makes it really easy and I absolutely love it'),
  Cue(a + n - 6, a + n, 'all you have to do is go to $brand.com slash more'),
];

void main() {
  test('reads the same frames whole and in pieces', () {
    final b = file('content');
    final whole = scan(b);
    final pieces = Mp3Scanner();
    for (var i = 0; i < b.length; i += 777) {
      pieces.add(b.sublist(i, i + 777 < b.length ? i + 777 : b.length));
    }
    final s = pieces.close()!;
    expect(s.hashes, whole.hashes);
    expect(s.offsets, whole.offsets);
    expect(whole.duration, greaterThan(5));
    expect(Mp3Scanner.scan(Uint8List(9000)), isNull);
  });

  test('two copies with other ads give them away', () {
    final (a, mid, end) = served(150, 'ad1', 'ad2');
    final (b, _, _) = served(150, 'ad2');
    final r = detect(scan(a), copy: scan(b).hashes);
    expect(covers(r.cuts, mid), isTrue);
    expect(covers(r.cuts, end), isTrue);
    expect(total(r.cuts), mid.length + end.length);
    expect(r.learned, isNotEmpty);
  });

  test('the same copy says nothing', () {
    final s = scan(served(150, '').$1);
    expect(detect(s, copy: s.hashes).cuts, isEmpty);
    expect(detect(s, peers: [s.hashes]).cuts, isEmpty);
  });

  test('an ad that is in another episode is found', () {
    final (a, mid, _) = served(200, 'ad1');
    final other = BytesBuilder()
      ..add(file('ad2'))
      ..add(file('ad1'));
    final r = detect(scan(a), peers: [scan(other.takeBytes()).hashes]);
    expect(covers(r.cuts, mid), isTrue);
    expect(total(r.cuts), mid.length);
  });

  test('an ad heard once is known, also after saving', () {
    final ad = scan(file('ad1'));
    final heard = Uint32List.sublistView(ad.hashes, ad.info);
    var library = AdLibrary()..learn([heard, heard]);
    expect(library.length, 1);
    library = AdLibrary.read(library.write());
    final (a, mid, _) = served(120, 'ad1');
    final r = detect(scan(a), library: library);
    expect(covers(r.cuts, mid), isTrue);
    expect(r.cuts.first.why, Why.heard);
  });

  test('without any sponsors to look for, the ads are still found', () async {
    final (a, _, _) = served(150, 'ad1', 'ad2');
    final files = MemoryFiles()..blobs['e.mp3'] = a;
    final client = MockClient((_) async => http.Response('', 404));
    final result = await AdChecker(client, files, MemoryStorage()).check(
      const Show(id: 's', source: ShowSource.feed, title: 'Show'),
      Episode(
        id: 'e',
        show: 's',
        title: 'One',
        url: 'https://example.com/e.mp3',
        published: DateTime(2026),
      ),
      'e.mp3',
      const AdWishes(sponsors: false, secondCopy: false),
    );
    expect(result.report.length, greaterThan(5));
  });

  test('reads transcripts of each kind', () {
    final vtt = parseTranscript(
      'WEBVTT\n\n1\n00:01.000 --> 00:04.500\n<v Roger>Hello\nthere\n',
      'text/vtt',
    );
    expect((vtt.single.from, vtt.single.to), (1, 4.5));
    expect((vtt.single.text, vtt.single.speaker), ('Hello there', 'Roger'));
    final srt = parseTranscript('1\n00:00:01,000 --> 00:00:02,000\nHi', '');
    expect(srt.single.text, 'Hi');
    final json = parseTranscript(
      '{"segments":[{"startTime":1,"endTime":2,"body":"Hi","speaker":"A"}]}',
      'application/json',
    );
    expect(json.single.speaker, 'A');
  });

  test('a sponsor read ends with its last offer', () {
    var t = -5.0;
    final cues = [
      for (final line in [
        'Support for the show comes from Wayfair.',
        'The holidays are near.',
        'Maybe some mugs.',
        'Or pillows.',
        'Or a sideboard, like mine.',
        'Head to Wayfair.com to shop all things home.',
        "That's spelled W-A-Y-F-A-I-R dot com.",
        'Philosophy is old.',
        'Aristotle said things.',
        'Many things.',
        'About minds.',
        'And more.',
        'Still more.',
      ])
        Cue(t += 5, t + 5, line),
    ];
    final r = reads(cues);
    expect((r.single.from, r.single.to), (0, 35));
  });

  test('chapters and notes that name sponsors', () {
    final s = adChapters(const [
      NamedTime(0, 0, 'Intro'),
      NamedTime(65, 0, 'Sponsor: Acme'),
      NamedTime(130, 0, 'The interview'),
      NamedTime(900, 960, 'Ad break'),
      NamedTime(1200, 0, "Adams' story"),
    ], 1500);
    expect([for (final x in s) (x.from, x.to)], [(65, 130), (900, 960)]);
    final n = notesChapters(
      'Thanks\nTimestamps\n(00:00:00) Arthur Brooks\n(00:02:40) Science\n'
      '(00:17:35) Sponsors: OurPlace & Helix Sleep\n(00:20:41) Reflection\n',
    );
    expect((n.length, n[2].from), (4, 1055));
    expect(notesChapters('(00:00:00) A\n(00:10:00) B'), isEmpty);
    expect(notesChapters('0:00 A\n10:00 B\n5:00 C\n12:00 D'), isEmpty);
  });

  test('which timeline a source is on', () {
    expect(fit(1806.4, 1806, 1961), Timeline.clean);
    expect(fit(1961, 1806, 1961.5), Timeline.original);
    expect(fit(1850, 1806, 1961), Timeline.none);
    expect(fit(1803, 1806, 1961, transcript: true), Timeline.clean);
    expect(fit(1961.8, 1655.4, 2046.1, transcript: true), Timeline.none);
  });

  test('a transcript of a copy with other ads is lined up', () {
    final cues = [
      ...talk(0, 1677.5),
      ...read(1677.5, 124, 'theway'),
      ...talk(1801.5, 3621),
      ...read(3621, 120, 'drinkag1'),
      ...talk(3741, 7470),
    ];
    final p = place(cues, const [
      Slot(1677.35, 1678.84),
      Slot(3497.4, 3498.9),
    ], 7238)!;
    expect((p.slots, p.reads.length), (2, 0));
    expect(p.at(1700), isNull);
    expect(p.at(100), 100);
    expect(p.at(2000), closeTo(2000 - (1801.5 - 1678.84), 1.5));
    expect(p.at(5000), closeTo(5000 - (3741 - 3498.9), .5));
    expect(place(cues, const [Slot(1677.35, 1678.84)], 7000), isNull);
    expect(place(cues, const [], 7238), isNull);
  });

  test('a read in the episode itself is in the download too', () {
    final cues = [
      ...talk(0, 1470),
      ...read(1470, 90, 'squarespace'),
      ...talk(1560, 3059),
    ];
    final p = place(cues, const [
      Slot(600, 630, ad: true),
      Slot(1500, 1501.5),
    ], 3000.5)!;
    expect((p.slots, p.reads.length), (1, 0));
    expect(p.at(700), closeTo(730, .5));
  });

  test('checks a download against a second copy', () async {
    final (a, mid, end) = served(150, 'ad1', 'ad2');
    final (b, _, _) = served(150, 'ad2');
    final asked = <String>[];
    final client = MockClient.streaming((r, _) async {
      asked.add('${r.headers['Range']}');
      return http.StreamedResponse(
        Stream.value(r.headers['Range'] == null ? b : b.sublist(0, 1)),
        r.headers['Range'] == null ? 200 : 206,
        headers: {'content-range': 'bytes 0-0/${b.length}'},
      );
    });
    final files = MemoryFiles()..blobs['e.mp3'] = a;
    final storage = MemoryStorage();
    final result = await AdChecker(client, files, storage).check(
      const Show(id: 's', source: ShowSource.feed, title: 'Show'),
      Episode(
        id: 'e',
        show: 's',
        title: 'One',
        url: 'https://example.com/e.mp3',
        published: DateTime(2026),
      ),
      'e.mp3',
      const AdWishes(),
    );
    final s = scan(a);
    final skips = result.report.skips;
    expect(asked, ['bytes=0-0', 'null']);
    expect(skips.length, 2);
    expect(skips.first.from, closeTo(s.at(mid.from), .1));
    expect(skips.last.to, closeTo(s.at(end.to), .1));
    expect(result.report.summary, startsWith('2 ads found'));
    expect(files.blobs.keys, containsAll(['ads/known', 'ads/e']));
    expect(jsonDecode(storage.files['ad-index']!), [
      ['s', 'e'],
    ]);
  });
}
