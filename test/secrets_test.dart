import 'package:cadence/app.dart';
import 'package:cadence/core/models.dart';
import 'package:cadence/data/files.dart';
import 'package:cadence/data/secrets.dart';
import 'package:cadence/data/storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'screens.dart' show quietSystem;

void main() {
  quietSystem();
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> keychain;
  late FakeNet net;
  late MemoryStorage disk;
  late MemoryFiles files;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    keychain = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            keychain.add(call.method);
            return null;
          },
        );
    disk = MemoryStorage();
    files = MemoryFiles();
    addAudiobookshelf(net = FakeNet());
    net.on(
      'GET',
      'https://abs.example/api/libraries/lib2/items',
      (_, _) => {
        'results': [
          {
            'id': 'pod1',
            'updatedAt': 1,
            'media': {
              'metadata': {'title': 'Harbour Radio'},
            },
          },
        ],
      },
    );
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  /// The app as it starts on a Mac that has [disk].
  Future<Services> start() async {
    final app = Services(
      storage: disk,
      secrets: systemSecrets(disk),
      files: files,
      client: net.client,
      engine: FakeEngine(),
    );
    await app.load();
    return app;
  }

  Future<Account> signIn(Services app) async {
    final account = await app.library.signIn(
      ServerKind.audiobookshelf,
      'abs.example',
      'root',
      'right',
    );
    while (app.library.syncing.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await app.refresh();
    return account;
  }

  test('a Mac never touches its keychain', () async {
    final app = await start();
    final account = await signIn(app);
    await app.flush();
    expect(disk.files['sign-ins'], contains('session-${account.id}'));

    // The next version of the app has it too.
    final again = await start();
    expect(again.library.problems, isEmpty);
    await again.refresh();
    expect(again.library.servers.keys, [account.id]);

    await again.library.signOut(account);
    expect(disk.files.keys, isNot(contains('sign-ins')));
    expect(keychain, isEmpty);
  });

  test('phones keep theirs where they were', () async {
    for (final phone in [TargetPlatform.iOS, TargetPlatform.android]) {
      debugDefaultTargetPlatformOverride = phone;
      await systemSecrets(disk).write('a', 'b');
      expect(disk.files, isEmpty);
    }
    expect(keychain, ['write', 'write']);
  });

  test('no other document has a sign-in in it', () async {
    final app = await start();
    final account = await signIn(app);
    await app.secrets.write('search-keys', '{"youtube": "very secret"}');
    await app.flush();
    final secret = app.library.servers[account.id]!;
    expect(secret, isNotNull);
    for (final MapEntry(:key, :value) in disk.files.entries) {
      if (key == 'sign-ins') continue;
      expect(value, isNot(contains('very secret')), reason: key);
      expect(value, isNot(contains('"access"')), reason: key);
    }
  });

  test(
    'the first start after the keychain: only the sign-in is gone',
    () async {
      final before = await start();
      final account = await signIn(before);
      final book = before.library.books.first;
      final books = before.library.books.length;
      expect(before.podcasts.shows.map((s) => s.title), ['Harbour Radio']);
      // Something the server has not heard of yet.
      net.offline = true;
      await before.library.setStatus(book, ReadStatus.read);
      await before.flush();
      net.offline = false;
      disk.files.remove('sign-ins');

      final app = await start();
      expect(app.library.problems[account.id], 'Signed out');
      await app.refresh();
      await app.flush();
      expect(app.library.books, hasLength(books));
      expect(app.library.status(book), ReadStatus.read);
      expect(app.podcasts.shows.map((s) => s.title), ['Harbour Radio']);

      // And with it, it all goes on where it was.
      net.requests.clear();
      expect((await signIn(app)).id, account.id);
      expect(
        app.library.accounts.where((a) => a.id == account.id),
        hasLength(1),
      );
      expect(app.library.problems, isEmpty);
      final told = net.to('PATCH', '/api/me/progress/${book.remote}');
      expect(told.single.body, contains('"isFinished":true'));

      // Who signs out for good takes the podcasts along.
      await app.library.signOut(account);
      await app.refresh();
      expect(app.podcasts.shows, isEmpty);
    },
  );

  test('two changes at once are both kept', () async {
    final secrets = FileSecrets(disk);
    await Future.wait([secrets.write('a', '1'), secrets.write('b', '2')]);
    final again = FileSecrets(disk);
    expect((await again.read('a'), await again.read('b')), ('1', '2'));
  });

  test('a damaged file means signing in again', () async {
    await disk.write('sign-ins', '{"a": 4');
    final secrets = FileSecrets(disk);
    expect(await secrets.read('a'), isNull);
    await secrets.write('a', '1');
    expect(await FileSecrets(disk).read('a'), '1');
  });
}
