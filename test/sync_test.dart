import 'dart:async';
import 'dart:convert';

import 'package:cadence/app.dart';
import 'package:cadence/core/models.dart';
import 'package:cadence/data/storage.dart';
import 'package:cadence/main.dart';
import 'package:cadence/ui/book_page.dart';
import 'package:cadence/ui/library_page.dart';
import 'package:cadence/ui/servers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fakes.dart';
import 'screens.dart' show quietSystem, settle;

late FakeNet net;
late FakeOrbit orbit;
late Services app;

Future<void> signIn({bool both = false}) async {
  app = servicesFor(net = FakeNet());
  orbit = FakeOrbit(net);
  addAudiobookshelf(net);
  await app.load();
  await app.library.signIn(
    ServerKind.bookorbit,
    'bo.example',
    'reader',
    'right',
  );
  if (both) {
    await app.library.signIn(
      ServerKind.audiobookshelf,
      'abs.example',
      'root',
      'right',
    );
  }
  await synced();
}

/// Signing in looks for books by itself.
Future<void> synced() async {
  while (app.library.syncing.isNotEmpty) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  await app.library.sync();
}

Book named(String title) =>
    app.library.books.firstWhere((b) => b.title == title);

void main() {
  quietSystem();

  group('BookOrbit', () {
    test('what is said here is known there, and the other way', () async {
      await signIn();
      final lib = app.library, b = named('Middlemarch');
      expect(lib.status(b), ReadStatus.unread);
      await lib.setStatus(b, ReadStatus.onHold);
      await lib.rate(b, 4.5);
      await lib.setNote(b, 'Slow and good');
      expect(orbit.said[1], containsPair('status', 'on_hold'));
      expect(orbit.said[1], containsPair('rating', 4.5));
      expect(orbit.said[1], containsPair('note', 'Slow and good'));

      // Another device takes it up again.
      orbit.said[1]!.addAll({
        'status': 'rereading',
        'at': DateTime.now()
            .add(const Duration(minutes: 1))
            .toUtc()
            .toIso8601String(),
      });
      await lib.sync();
      expect(lib.status(b), ReadStatus.rereading);
      expect(lib.opinion(b.id)!.rating, 4.5);
      expect(
        lib.sections.books(Section.reading, const Lens()).map((b) => b.title),
        ['Middlemarch'],
      );
    });

    test('a book and its audiobook each have their own place', () async {
      await signIn();
      final lib = app.library;
      String at(int hours) => DateTime.now()
          .subtract(Duration(hours: hours))
          .toUtc()
          .toIso8601String();
      orbit.said[2] = {'status': 'reading', 'at': at(5)};
      orbit.read[2] = {'percentage': 20, 'cfi': '/6/4', 'updatedAt': at(5)};
      orbit.heard[2] = {'percentage': 55, 'updatedAt': at(1)};
      await lib.sync();
      final b = named('Emma'), p = lib.place(b.id)!;
      expect(p.read, closeTo(.2, .001));
      expect(p.heard, closeTo(.55, .001));

      // The list says the same as before, although the audio went on.
      orbit.heard[2] = {'percentage': 70, 'updatedAt': at(0)};
      await lib.sync();
      expect(lib.place(b.id)!.heard, closeTo(.7, .001));
      expect(lib.place(b.id)!.read, closeTo(.2, .001));

      await lib.forget(b, text: false);
      expect(orbit.heard, isEmpty);
      expect(orbit.read[2], isNotNull);
      expect(lib.place(b.id)!.heard, 0);
      expect(lib.place(b.id)!.read, closeTo(.2, .001));

      await lib.forget(b);
      expect(orbit.read, isEmpty);
      expect(lib.status(b), ReadStatus.unread);
    });

    test('what it would not take is kept, and sent again', () async {
      await signIn();
      final lib = app.library, b = named('Middlemarch');
      orbit.forbids = true;
      await lib.setStatus(b, ReadStatus.want);
      expect(orbit.said, isEmpty);
      expect(lib.status(b), ReadStatus.want);
      final a = lib.accountOf(b);
      expect(lib.troubleOf(a), contains('did not take your changes'));
      expect(Health.of(lib, a), Health.some);
      await lib.sync();
      expect(lib.status(b), ReadStatus.want);

      orbit.forbids = false;
      await lib.sync();
      expect(orbit.said[1], containsPair('status', 'want_to_read'));
      expect(lib.troubleOf(a), isNull);
      expect(lib.wanted.map((b) => b.id), [b.id]);
    });

    test('without a connection it waits, over a restart too', () async {
      final disk = MemoryStorage();
      net = FakeNet();
      orbit = FakeOrbit(net);
      app = servicesFor(net, disk: disk);
      await app.load();
      await app.library.signIn(
        ServerKind.bookorbit,
        'bo.example',
        'reader',
        'right',
      );
      await synced();
      net.offline = true;
      final b = named('Middlemarch');
      await app.library.setStatus(b, ReadStatus.abandoned);
      await app.library.savePlace(b, Place(read: .3, updated: DateTime.now()));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(orbit.said, isEmpty);
      app.library.rest();

      final saved = jsonDecode((await disk.read('state'))!) as Json;
      expect(saved['unsent'], [b.id]);
      net.offline = false;
      await app.library.sync();
      app.library.rest();
      expect(orbit.read[1], containsPair('percentage', 30.0));
      // Reading on took it up again.
      expect(orbit.said[1], containsPair('status', 'reading'));
    });
  });

  test('books to read later from before there were statuses', () async {
    final disk = MemoryStorage();
    disk.files['state'] = jsonEncode({
      'places': <String, Object>{},
      'shelves': [
        {
          'id': 'want',
          'name': 'Want to Read',
          'books': ['x:2', 'x:1'],
        },
        // Collections are gone.
        {
          'id': 'c',
          'name': 'Rainy days',
          'books': ['x:2'],
        },
      ],
      'marks': <String, Object>{},
      'unsent': <String>[],
      'finished': <String>[],
      'outbox': <Object>[],
    });
    final app = servicesFor(FakeNet(), disk: disk);
    await app.load();
    expect(app.library.shelves, isEmpty);
    expect(app.library.opinion('x:1')!.status, ReadStatus.want);
    expect(
      app.library
          .opinion('x:2')!
          .updated
          .isAfter(app.library.opinion('x:1')!.updated),
      isTrue,
    );
  });

  test('one server or one library at a time', () async {
    await signIn(both: true);
    final lib = app.library, b = named('Emma');
    expect(lib.manyOrigins, isTrue);
    expect(lib.sections.all(const Lens()).length, 3 + demoBooks.length);
    expect(lib.sections.all(Lens(origin: b.account)).length, 3);
    expect(lib.sections.all(Lens(origin: '${b.account}/1')).length, 3);
    expect(lib.sections.all(Lens(origin: '${b.account}/2')), isEmpty);
    expect(
      lib.sections
          .all(Lens(audio: true, origin: b.account))
          .map((b) => b.title),
      unorderedEquals(['Emma', 'Persuasion']),
    );
    expect(lib.origin(b), 'BookOrbit · Novels');
  });

  test('green, yellow and red', () {
    expect(Health.all([Health.on, Health.on]), Health.on);
    expect(Health.all([Health.on, Health.off]), Health.some);
    expect(Health.all([Health.unknown, Health.off]), Health.some);
    expect(Health.all([Health.off, Health.off]), Health.off);
    expect(Health.all([Health.off]), Health.off);
    expect(Health.all([Health.on, Health.unknown]), Health.unknown);
  });

  testWidgets('servers that cannot be reached are asked again', (t) async {
    await t.runAsync(() => signIn(both: true));
    final lib = app.library;
    await t.pumpWidget(CadenceApp(app, home: const LibraryPage()));
    await settle(t);
    // Also on a screen on its side, which has no large title.
    Finder sign(String label) => find.bySemanticsLabel('Servers, $label');
    expect(sign('connected'), findsOneWidget);

    // One of the two goes away.
    var gone = true;
    net.on(
      'POST',
      'https://bo.example/api/v1/books/query',
      (_, _) => gone
          ? http.Response('{"message":"Bad gateway"}', 502)
          : {'items': <Object>[], 'total': 0},
    );
    unawaited(lib.sync());
    await settle(t);
    expect(sign('trouble with BookOrbit'), findsOneWidget);
    expect(find.textContaining('Bad gateway'), findsNothing);
    await t.tap(sign('trouble with BookOrbit'));
    await settle(t);
    expect(find.textContaining('Cadence keeps trying'), findsOneWidget);
    expect(find.text('Try Again'), findsOneWidget);

    // Nobody does anything, and it is there again.
    gone = false;
    await t.pump(const Duration(minutes: 1));
    await settle(t);
    expect(sign('connected'), findsOneWidget);
    expect(lib.unreachable, isEmpty);

    net.offline = true;
    unawaited(lib.sync());
    await settle(t);
    expect(sign('not connected'), findsOneWidget);
    lib.rest();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 5));
  });

  testWidgets('nothing deletes a book on a server', (t) async {
    await t.runAsync(() => signIn(both: true));
    for (final title in ['Emma', 'Pride and Prejudice']) {
      final b = named(title);
      await t.runAsync(() => app.library.desk(b)!.rights());
      await t.pumpWidget(CadenceApp(app, home: BookPage(b)));
      await settle(t);
      await t.tap(find.bySemanticsLabel('More').hitTestable().first);
      await settle(t);
      expect(find.text('Edit Details…'), findsOneWidget);
      expect(find.textContaining('Delete'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 5));
    }
  });
}
