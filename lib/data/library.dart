import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/again.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../servers/api.dart';
import '../servers/audiobookshelf.dart';
import '../servers/bookorbit.dart';
import '../servers/desk.dart';
import '../servers/server.dart';
import 'downloads.dart';
import 'files.dart';
import 'saver.dart';
import 'secrets.dart';
import 'sections.dart';
import 'settings.dart';
import 'storage.dart';

/// Before version 1.1, books to read later were on a shelf with this name.
const _oldWant = 'want';

/// Every book, from every server and from this device, and what the user did
/// with it. All of it works offline; what the servers have not heard yet waits.
class Library extends ChangeNotifier {
  Library({
    required this.storage,
    required this.secrets,
    required this.client,
    required this.files,
    required this.settings,
    required this.downloads,
  });

  final Storage storage;
  final SecretStore secrets;
  final http.Client client;
  final LocalFiles files;
  final Settings settings;
  final Downloads downloads;

  List<Account> accounts = [];
  final servers = <String, BookServer>{};
  final _books = <String, Map<String, Book>>{};
  final _places = <String, Place>{};
  final _opinions = <String, Opinion>{};
  List<Shelf> shelves = [];
  final _marks = <String, List<Mark>>{};

  /// The libraries of each server, to name them where a book is shown.
  final _libraries = <String, List<ServerLibrary>>{};

  /// Books whose place a server has not heard yet, and whose status.
  final _unsent = <String>{};
  final _unsentStatus = <String>{};

  /// Marks, ratings and notes to send once the server answers again.
  List<Json> _outbox = [];

  final syncing = <String>{};
  final problems = <String, String>{};

  /// When each server last answered.
  final heardFrom = <String, DateTime>{};

  /// Servers that cannot be reached. They are asked again before long.
  final unreachable = <String>{};
  late final _again = Again(_askAgain);

  /// Servers that answered but would not take a change, and what they said.
  /// The change is kept here, and tried again.
  final refused = <String, String>{};

  /// What a server that answers would not give, beside its books.
  final missing = <String, String>{};

  /// Goes up with every change, for lists that are worked out from all books.
  int version = 0;
  late final sections = Sections(this);

  @override
  void notifyListeners() {
    version++;
    super.notifyListeners();
  }

  late final _account = Saver(storage, 'accounts', () => accounts);
  late final _state = Saver(
    storage,
    'state',
    () => {
      'places': _places,
      'opinions': _opinions,
      'shelves': shelves,
      'marks': _marks,
      'libraries': _libraries,
      'unsent': _unsent.toList(),
      'finished': _unsentStatus.toList(),
      'outbox': _outbox,
    },
  );

  // Reading

  Iterable<Book> get books => _books.values.expand((b) => b.values);
  int get length => _books.values.fold(0, (n, b) => n + b.length);
  Book? book(String id) =>
      _books[id.substring(0, id.indexOf(':').clamp(0, id.length))]?[id];
  Place? place(String id) => _places[id];
  List<Mark> marks(String book) => _marks[book] ?? const [];

  /// The books with highlights, the last marked first.
  List<Book> get highlighted {
    final at = <Book, DateTime>{};
    _marks.forEach((id, all) {
      for (final m in all) {
        if (!m.isHighlight) continue;
        final b = book(id);
        if (b == null) break;
        if (at[b]?.isBefore(m.created) ?? true) at[b] = m.created;
      }
    });
    return at.keys.toList()..sort((a, b) => at[b]!.compareTo(at[a]!));
  }

  /// What is wrong with a server, or what it would not take.
  String? troubleOf(Account a) =>
      problems[a.id] ??
      switch (refused[a.id]) {
        final why? =>
          'It did not take your changes: '
              '${why.endsWith('.') ? why : '$why.'} Cadence keeps them, and '
              'tries again.',
        null => null,
      };
  bool get hasServer => accounts.any((a) => a.kind != ServerKind.device);
  BookServer? serverOf(Book b) => servers[b.account];

  CoverSource? cover(Book b, {bool large = false}) =>
      b.account == Account.device.id
      ? b.cover == null
            ? null
            : CoverSource('device-${b.remote}', 'file:art/${b.cover}')
      : serverOf(b)?.cover(b, large: large);

  Opinion? opinion(String id) => _opinions[id];

  /// How far someone is with a book: what they said, or else what they did.
  ReadStatus status(Book b) {
    final p = _places[b.id], o = _opinions[b.id], said = o?.status;
    if (said == ReadStatus.unread &&
        !(p?.finished ?? false) &&
        !(p?.updated.isAfter(o!.updated) ?? false)) {
      return ReadStatus.unread;
    }
    if (p?.finished ?? false) {
      return said == ReadStatus.skimmed || said == ReadStatus.abandoned
          ? said!
          : ReadStatus.read;
    }
    if (said != null && said != ReadStatus.unread && said != ReadStatus.read) {
      return said;
    }
    return p?.started ?? false ? ReadStatus.reading : ReadStatus.unread;
  }

  /// When someone last did something with it.
  DateTime touched(Book b) {
    final p = _places[b.id]?.updated, o = _opinions[b.id]?.updated;
    if (p == null || o == null) return p ?? o ?? DateTime(1970);
    return p.isAfter(o) ? p : o;
  }

  /// Everything someone is in the middle of, the latest first.
  List<Book> get current => _with((s) => s.open);

  /// The books to read later, the latest first.
  List<Book> get wanted => _with((s) => s == ReadStatus.want);

  /// Every book with this status. Most have none, and are not looked at.
  List<Book> withStatus(ReadStatus s) => switch (s) {
    ReadStatus.read => finished,
    ReadStatus.unread => [
      for (final b in books)
        if (status(b) == s) b,
    ],
    _ => _with((x) => x == s),
  };

  List<Book> _with(bool Function(ReadStatus) test) => [
    for (final id in {..._places.keys, ..._opinions.keys})
      if (book(id) case final b? when test(status(b))) b,
  ]..sort((a, b) => touched(b).compareTo(touched(a)));

  List<Book> get finished => [
    for (final e in _places.entries)
      if (e.value.finished) ?book(e.key),
  ]..sort((a, b) => finishedAt(b).compareTo(finishedAt(a)));

  DateTime finishedAt(Book b) =>
      _places[b.id]!.finishedAt ?? _places[b.id]!.updated;

  // Where a book is from

  Account accountOf(Book b) => accounts.firstWhere(
    (a) => a.id == b.account,
    orElse: () => Account.device,
  );

  /// The server's kind, with its address when there are two of a kind.
  String nameOf(Account a) {
    final twins = accounts.where((x) => x.kind == a.kind).length > 1;
    if (!twins || a.kind == ServerKind.device) return a.serverName;
    return '${a.serverName} (${Uri.tryParse(a.url)?.host ?? a.url})';
  }

  List<ServerLibrary> librariesOf(Account a) => _libraries[a.id] ?? const [];

  /// The name of the library within the server; empty when it is not known.
  String libraryName(Book b) =>
      _libraries[b.account]
          ?.where((l) => l.id == b.library)
          .firstOrNull
          ?.name ??
      '';

  /// `BookOrbit · Novels`.
  String origin(Book b) {
    final server = nameOf(accountOf(b)), library = libraryName(b);
    return library.isEmpty ? server : '$server · $library';
  }

  /// Whether books come from more than one place, so that it is worth saying.
  bool get manyOrigins => _books.values.where((b) => b.isNotEmpty).length > 1;

  List<Book> on(Shelf s) => [for (final id in s.books) ?book(id)];

  List<Book> inSeries(String series) => Sections.inOrder([
    for (final b in books)
      if (b.series == series) b,
  ]);

  List<Book> by(String author) => [
    for (final b in books)
      if (b.author == author || b.authors.contains(author)) b,
  ];

  /// [list] as the user wants it sorted.
  List<Book> sorted(Iterable<Book> list, [BookSort? by]) {
    final out = list.toList();
    DateTime latest(Book b) {
      final at = touched(b);
      return at.isAfter(b.added) ? at : b.added;
    }

    switch (by ?? settings.sort) {
      case BookSort.recent:
        out.sort((a, b) => latest(b).compareTo(latest(a)));
      case BookSort.added:
        out.sort((a, b) => b.added.compareTo(a.added));
      case BookSort.title:
        final keys = {for (final b in out) b: sortTitle(b.title)};
        out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
      case BookSort.author:
        final keys = {
          for (final b in out)
            b:
                '${fold(b.author.split(',').first.split(' ').last)} '
                '${fold(b.author)} ${sortTitle(b.title)}',
        };
        out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
      case BookSort.series:
        final keys = {
          for (final b in out)
            b: b.series.isEmpty
                ? '~${sortTitle(b.title)}'
                : '${sortTitle(b.series)} ${b.seriesIndex.padLeft(8, '0')}',
        };
        out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
    }
    return out;
  }

  /// The same, with the books of a series as one where there are several and
  /// the user wants that.
  List<Bundle> shelved(Iterable<Book> list) {
    final all = sorted(list), series = <String, List<Book>>{};
    if (!settings.bySeries) {
      return [
        for (final b in all) (name: b.title, books: [b]),
      ];
    }
    for (final b in all) {
      if (b.series.isNotEmpty) (series[b.series] ??= []).add(b);
    }
    final out = <Bundle>[];
    final seen = <String>{};
    for (final b in all) {
      final some = series[b.series] ?? const [];
      if (some.length < 2) {
        out.add((name: b.title, books: [b]));
      } else if (seen.add(b.series)) {
        // Another list, as this one is still walked through.
        out.add((name: b.series, books: Sections.inOrder([...some])));
      }
    }
    if (settings.sort == BookSort.title) {
      final keys = {for (final g in out) g: sortTitle(g.name)};
      out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
    }
    return out;
  }

  // Loading and signing in

  Future<void> load() async {
    final list = await storage.read('accounts');
    if (list != null) {
      accounts = [
        for (final a in jsonDecode(list) as List) Account.fromJson(a as Json),
      ];
    }
    if (!accounts.any((a) => a.kind == ServerKind.device)) {
      accounts = [...accounts, Account.device];
    }
    final state = await storage.read('state');
    if (state != null) {
      final j = jsonDecode(state) as Json;
      (j['places'] as Json).forEach(
        (k, v) => _places[k] = Place.fromJson(v as Json),
      );
      (j['opinions'] as Json? ?? const {}).forEach(
        (k, v) => _opinions[k] = Opinion.fromJson(v as Json),
      );
      (j['libraries'] as Json? ?? const {}).forEach(
        (k, v) => _libraries[k] = [
          for (final l in v as List) ServerLibrary.fromJson(l as Json),
        ],
      );
      final all = (j['shelves'] as List).cast<Json>();
      shelves = [
        for (final s in all)
          // Those without a kind were collections, up to version 1.0.20.
          if (s['kind'] != null) Shelf.fromJson(s),
      ];
      for (final s in all.where((s) => s['id'] == _oldWant)) {
        // Oldest first, so that the latest stays at the front.
        final books = (s['books'] as List).cast<String>();
        for (final (i, id) in books.reversed.indexed) {
          if (_places[id]?.started ?? false) continue;
          _opinions[id] = Opinion(
            status: ReadStatus.want,
            updated: DateTime.now().add(Duration(milliseconds: i)),
          );
          _unsentStatus.add(id);
        }
      }
      (j['marks'] as Json).forEach(
        (k, v) =>
            _marks[k] = [for (final m in v as List) Mark.fromJson(m as Json)],
      );
      _unsent.addAll((j['unsent'] as List).cast<String>());
      _unsentStatus.addAll((j['finished'] as List).cast<String>());
      _outbox = (j['outbox'] as List).cast<Json>().toList();
    }
    for (final a in accounts) {
      final text = await storage.read('books-${a.id}');
      _books[a.id] = {
        if (text != null)
          for (final j in jsonDecode(text) as List)
            '${a.id}:${(j as Json)['r']}': Book.fromJson(j),
      };
      if (a.kind == ServerKind.device) continue;
      final session = await secrets.read('session-${a.id}');
      if (session == null) {
        problems[a.id] = 'Signed out';
      } else {
        _open(a, Session.fromJson(jsonDecode(session) as Json));
      }
    }
    notifyListeners();
  }

  void _open(Account a, Session session) {
    Future<void> keep(Session s) =>
        secrets.write('session-${a.id}', jsonEncode(s));
    servers[a.id] = a.kind == ServerKind.audiobookshelf
        ? Audiobookshelf(
            a,
            client,
            session,
            onSession: keep,
            device: settings.device(newId),
          )
        : BookOrbit(a, client, session, onSession: keep);
  }

  /// Signs in, or in again. An empty [user] means that [password] is an API key.
  Future<Account> signIn(
    ServerKind kind,
    String address,
    String user,
    String password,
  ) async {
    final url = cleanAddress(address);
    final (name, session) = await (kind == ServerKind.audiobookshelf
        ? Audiobookshelf.signIn(client, url, user.trim(), password)
        : BookOrbit.signIn(client, url, user.trim(), password));
    final same = accounts
        .where((a) => a.kind == kind && a.url == url && a.user == name)
        .firstOrNull;
    final account =
        same ??
        Account(id: newId().substring(0, 8), kind: kind, url: url, user: name);
    if (same == null) accounts = [account, ...accounts];
    await secrets.write('session-${account.id}', jsonEncode(session));
    _books.putIfAbsent(account.id, () => {});
    problems.remove(account.id);
    _open(account, session);
    await _account.now();
    notifyListeners();
    unawaited(sync(only: account.id));
    return account;
  }

  /// Forgets a server and everything that came from it.
  Future<void> signOut(Account a) async {
    accounts = [
      for (final b in accounts)
        if (b.id != a.id) b,
    ];
    servers.remove(a.id);
    problems.remove(a.id);
    final gone = _books.remove(a.id)?.keys.toSet() ?? {};
    refused.remove(a.id);
    missing.remove(a.id);
    unreachable.remove(a.id);
    heardFrom.remove(a.id);
    _libraries.remove(a.id);
    _places.removeWhere((k, _) => gone.contains(k));
    _opinions.removeWhere((k, _) => gone.contains(k));
    _marks.removeWhere((k, _) => gone.contains(k));
    _unsent.removeAll(gone);
    _unsentStatus.removeAll(gone);
    _outbox.removeWhere((o) => gone.contains(o['book']));
    shelves = [
      for (final s in shelves)
        if (s.account != a.id)
          s.copyWith(books: s.books.where((b) => !gone.contains(b)).toList()),
    ];
    notifyListeners();
    await secrets.write('session-${a.id}', null);
    await storage.delete('books-${a.id}');
    for (final id in gone) {
      await downloads.remove('text:$id');
      await downloads.remove('audio:$id');
    }
    await _account.now();
    await _state.now();
  }

  Future<void> hide(Account a, String library, bool hidden) async {
    final next = a.copyWith(
      hidden: hidden
          ? {...a.hidden, library}
          : ({...a.hidden}..remove(library)),
    );
    accounts = [for (final b in accounts) b.id == a.id ? next : b];
    servers[a.id]?.account = next;
    await _account.now();
    notifyListeners();
    await sync(only: a.id);
  }

  // Keeping up with the servers

  /// Asks every server for its books and places, after telling it what it
  /// missed.
  Future<void> sync({String? only}) async {
    final due = [
      for (final s in servers.values)
        if ((only == null || only == s.account.id) && syncing.add(s.account.id))
          s,
    ];
    if (due.isEmpty) return;
    notifyListeners();
    await flushUnsent();
    await Future.wait(due.map(_syncOne));
  }

  void _tryLater() {
    if (unreachable.isNotEmpty) _again.later();
  }

  void _askAgain() {
    for (final id in unreachable.toList()) {
      unawaited(sync(only: id));
    }
  }

  /// Asks the servers that did not answer once more, at once.
  void tryAgain() {
    _again.wake();
    _askAgain();
  }

  /// While nobody looks, nothing is tried.
  void rest() => _again.rest();

  void _answered(String account) {
    heardFrom[account] = DateTime.now();
    unreachable.remove(account);
    if (unreachable.isEmpty) _again.done();
  }

  Future<void> _syncOne(BookServer s) async {
    final id = s.account.id, started = DateTime.now();
    try {
      final first = _books[id]?.isEmpty ?? true;
      final all = await s.books(
        // A first look fills as it arrives. Later ones replace all at once.
        onSome: first ? (some) => _take(id, some, started) : null,
      );
      if (!servers.containsKey(id)) return; // signed out meanwhile
      _take(id, all, started, whole: true);
      await _saveBooks(id);
      _answered(id);
      problems.remove(id);
      missing.remove(id);
      // Without one of these there are still the books.
      Future<T?> also<T>(String what, Future<T> Function() ask) async {
        try {
          return await ask();
        } on ServerException catch (e) {
          if (e.isOffline || e.isSignedOut) rethrow;
          missing[id] = 'It did not give its $what: ${e.message}';
          return null;
        }
      }

      if (await also('libraries', s.libraries) case final all?) {
        _libraries[id] = all;
      }
      unawaited(s.desk.rights().then((_) {}, onError: (_) {}));
      if (await also('lists', s.shelves) case final theirs?) {
        shelves = [
          for (final s in shelves)
            if (s.account != id) s,
          ...theirs,
        ];
      }
      if (await also('highlights', s.highlights) case final all?) {
        final by = <String, List<Mark>>{
          for (final k in _marks.keys)
            if (book(k)?.account == id) k: [],
        };
        for (final m in all) {
          if (book(m.book) != null) (by[m.book] ??= []).add(m);
        }
        by.forEach((k, v) => _takeMarks(k, v, highlights: true));
      }
      _state.soon();
      if (s is BookOrbit) unawaited(_lengths(id));
    } on ServerException catch (e) {
      problems[id] = e.isSignedOut
          ? 'The sign-in ran out. Sign in again.'
          : e.message;
      if (e.isOffline || e.status >= 500) unreachable.add(id);
    } catch (e) {
      debugPrint('$e');
      problems[id] = 'The server answered in a way Cadence does not know.';
    } finally {
      syncing.remove(id);
      notifyListeners();
      _tryLater();
    }
  }

  Future<void> _saveBooks(String account) => storage.write(
    'books-$account',
    jsonEncode(_books[account]!.values.toList()),
  );

  void _take(
    String account,
    Catalog c,
    DateTime started, {
    bool whole = false,
  }) {
    final old = _books[account] ?? const {};
    _books[account] = {
      for (final b in c.books) b.id: _withDetails(b, old[b.id]),
    };
    for (final b in c.books) {
      _takeOpinion(b.id, c.opinions[b.id], started);
      final theirs = c.places[b.id];
      if (theirs != null) {
        _takePlace(b.id, theirs, started);
      } else if (whole && !_isNews(b.id, started)) {
        // Someone reset it on the server.
        if (!(c.opinions[b.id]?.status?.open ?? false)) _places.remove(b.id);
      }
    }
    notifyListeners();
  }

  /// Something here is newer than what the server answered.
  bool _isNews(String id, DateTime started) =>
      _unsent.contains(id) ||
      _unsentStatus.contains(id) ||
      _outbox.any((o) => o['book'] == id && o['do'] == 'forget') ||
      (_places[id]?.updated.isAfter(started) ?? false);

  void _takePlace(String id, Place theirs, DateTime started) {
    if (_isNews(id, started)) return;
    final mine = _places[id];
    if (mine == null) {
      _places[id] = theirs;
      return;
    }
    final reads = (mine.read - theirs.read).abs() < .002;
    final hears = (mine.heard - theirs.heard).abs() < .002;
    final same = reads && hears;
    _places[id] = Place(
      // Not every list says the second.
      seconds: theirs.seconds > 0
          ? theirs.seconds
          : hears
          ? mine.seconds
          : 0,
      heard: theirs.heard,
      read: theirs.read,
      cfi: theirs.cfi ?? (reads ? mine.cfi : null),
      page: theirs.page ?? (reads ? mine.page : null),
      finished: theirs.finished,
      finishedAt: theirs.finished ? theirs.finishedAt ?? mine.finishedAt : null,
      updated: same && mine.updated.isAfter(theirs.updated)
          ? mine.updated
          : theirs.updated,
    );
  }

  void _takeOpinion(String id, Opinion? theirs, DateTime started) {
    final mine = _opinions[id];
    if (mine == null) {
      if (theirs != null && !theirs.isEmpty) _opinions[id] = theirs;
      return;
    }
    bool waits(String what) =>
        _outbox.any((o) => o['book'] == id && o['do'] == what);
    final keeps = servers[book(id)?.account]?.keepsOpinions ?? false;
    final news = _unsentStatus.contains(id) || mine.updated.isAfter(started);
    ReadStatus? status = theirs?.status;
    if (news) {
      status = mine.status;
    } else if (!keeps) {
      // This server knows less than what can be said here.
      status = switch (theirs?.status) {
        ReadStatus.onHold when mine.status?.aside ?? false => mine.status,
        null
            when mine.status == ReadStatus.want &&
                !(theirs?.updated.isAfter(mine.updated) ?? false) =>
          mine.status,
        final s => s,
      };
    }
    final next = Opinion(
      status: status,
      rating: keeps && !waits('rate') ? theirs?.rating ?? 0 : mine.rating,
      note: mine.note,
      begun: theirs?.begun ?? mine.begun,
      updated: news || theirs == null || status == mine.status
          ? (theirs != null && theirs.updated.isAfter(mine.updated) && !news
                ? theirs.updated
                : mine.updated)
          : theirs.updated,
    );
    next.isEmpty ? _opinions.remove(id) : _opinions[id] = next;
  }

  /// [b] with what was looked up before, which the list of all leaves out.
  static Book _withDetails(Book b, Book? d) {
    if (d == null) return b;
    final text = b.description.isEmpty && d.description.isNotEmpty;
    final length = b.duration <= 0 && d.duration > 0;
    if (!text && !length) return b;
    return Book.fromJson({
      ...b.toJson(),
      if (text) 'd': d.description,
      if (length) 'du': d.duration,
    });
  }

  /// Looks up what the list of all books leaves out.
  Future<void> lookUp(Book b) async {
    final s = serverOf(b);
    if (s is! BookOrbit) return;
    final j = await s.details(b);
    final now = book(b.id);
    if (now == null) return;
    final length = (j['audioMetadata'] as Json?)?['durationSeconds'] as num?;
    _books[b.account]![b.id] = Book.fromJson({
      ...now.toJson(),
      'd': j['description'] as String? ?? '',
      'du': ?length,
      'c': ?(now.cover == null ? null : j['coverVersion'] ?? now.cover),
    });
    final note = j['personalNote'] as String? ?? '';
    final mine = _opinions[b.id];
    if (note != (mine?.note ?? '') &&
        !_outbox.any((o) => o['book'] == b.id && o['do'] == 'note')) {
      _opinions[b.id] = (mine ?? Opinion(updated: DateTime(1970))).copyWith(
        note: note,
      );
      _state.soon();
    }
    notifyListeners();
  }

  /// The time left in the audiobooks someone is in, which needs their length.
  Future<void> _lengths(String account) async {
    final open = current.where(
      (b) => b.account == account && b.audio && b.duration <= 0,
    );
    try {
      await aFew(open.take(12), lookUp, 2);
      if (_books.containsKey(account)) await _saveBooks(account);
    } on ServerException {
      // Shown without it until next time.
    }
  }

  /// Sends what waited for the servers.
  Future<void> flushUnsent() async {
    for (final id in _unsent.toList()) {
      final b = book(id), p = _places[id];
      if (b == null || p == null) continue;
      if (await _send(b, () => _sendPlace(b, p))) _unsent.remove(id);
    }
    for (final id in _unsentStatus.toList()) {
      final b = book(id);
      if (b == null) continue;
      if (await _send(b, () => serverOf(b)!.setStatus(b, status(b)))) {
        _unsentStatus.remove(id);
      }
    }
    for (final job in _outbox.toList()) {
      final b = book(job['book'] as String);
      if (b == null) {
        _outbox.remove(job);
        continue;
      }
      if (job['mark'] == null) {
        final o = _opinions[b.id], s = serverOf(b);
        if (await _send(
          b,
          () => switch (job['do']) {
            'rate' => s!.rate(b, o?.rating ?? 0),
            'note' => s!.saveNote(b, o?.note ?? ''),
            _ => s!.forget(
              b,
              text: job['text'] as bool? ?? true,
              audio: job['audio'] as bool? ?? true,
            ),
          },
        )) {
          _outbox.remove(job);
        }
        continue;
      }
      final m = Mark.fromJson(job['mark'] as Json);
      final done = await _send(b, () async {
        final s = serverOf(b)!;
        // It may have reached the server since this was written down.
        final now = marks(b.id).where((x) => x.id == m.id).firstOrNull;
        switch (job['do']) {
          case 'add' when now != null:
            final remote = await s.addMark(b, now);
            if (remote != null) _replace(now.copyWith(remote: remote));
          case 'change' when now != null:
            await s.updateMark(b, now);
          case 'remove':
            await s.removeMark(b, m);
        }
      });
      if (done) _outbox.remove(job);
    }
    _state.soon();
  }

  Future<void> _sendPlace(Book b, Place p) async {
    final s = serverOf(b)!;
    await s.savePlace(b, p);
    // BookOrbit keeps the place in the audio with the playback.
    if (s is BookOrbit && b.audio && p.seconds > 0) {
      await (await s.listen(b)).report(p.seconds);
    }
  }

  /// True when it went through, or never will.
  Future<bool> _send(Book b, Future<void> Function() what) async {
    if (b.account == Account.device.id) return true;
    if (serverOf(b) == null) return false;
    try {
      await what();
      if (refused.remove(b.account) != null) notifyListeners();
      return true;
    } on ServerException catch (e) {
      if (e.status == 403) {
        // Someone can change what this account may do, so it is kept.
        if (refused[b.account] != e.message) {
          refused[b.account] = e.message;
          notifyListeners();
        }
        return false;
      }
      if (e.isOffline || e.status >= 500) {
        // It is sent when the server is there again.
        unreachable.add(b.account);
        _tryLater();
        return false;
      }
      return !e.isSignedOut;
    } catch (e) {
      debugPrint('$e');
      return true;
    }
  }

  // Places

  /// Keeps a place. [send] is off while the player tells the server itself.
  Future<void> savePlace(Book b, Place p, {bool send = true}) async {
    final before = _places[b.id];
    if (before == null || (p.fraction - before.fraction).abs() > .0005) {
      _carryOn(b, p);
    }
    _places[b.id] = p;
    if (p.finished && !(before?.finished ?? false)) {
      _unsentStatus.add(b.id);
    }
    if (send) _unsent.add(b.id);
    _state.soon();
    notifyListeners();
    if (!send) return;
    if (await _send(b, () => serverOf(b)!.savePlace(b, p)) &&
        identical(_places[b.id], p)) {
      _unsent.remove(b.id);
      _state.soon();
    }
  }

  /// Reading on in a book that was put aside takes it up again.
  void _carryOn(Book b, Place p) {
    final o = _opinions[b.id];
    final said = o?.status;
    if (p.finished || said == null || said.open) return;
    _opinions[b.id] = o!.withStatus(
      ReadStatus.reading,
      begun: o.begun ?? DateTime.now(),
    );
    if (said != ReadStatus.unread) {
      _unsentStatus.add(b.id);
      unawaited(_sendStatus(b));
    }
  }

  /// The place here is newer than what the server knows.
  bool owes(Book b) => _unsent.contains(b.id);

  /// The player could not tell the server; it is told later.
  void owe(Book b) {
    _unsent.add(b.id);
    _state.soon();
  }

  Future<void> setFinished(Book b, bool finished) =>
      setStatus(b, finished ? ReadStatus.read : ReadStatus.reading);

  Future<void> setStatus(Book b, ReadStatus status) async {
    final p = _places[b.id], now = DateTime.now();
    if (status == ReadStatus.read) {
      _places[b.id] = (p ?? Place(updated: now)).copyWith(
        finished: true,
        finishedAt: now,
      );
    } else if (p != null && p.finished) {
      // Audiobookshelf starts a book over when it is not finished any more.
      _places[b.id] = serverOf(b)?.keepsOpinions ?? false
          ? p.copyWith(finished: false)
          : Place(updated: now);
    }
    _opinions[b.id] = (_opinions[b.id] ?? Opinion(updated: now)).withStatus(
      status,
      begun: status.open ? now : null,
    );
    _unsentStatus.add(b.id);
    _state.soon();
    notifyListeners();
    await _sendStatus(b);
  }

  Future<void> _sendStatus(Book b) async {
    final s = status(b);
    if (await _send(b, () => serverOf(b)!.setStatus(b, s)) && status(b) == s) {
      _unsentStatus.remove(b.id);
      _state.soon();
    }
  }

  Future<void> rate(Book b, double rating) =>
      _say(b, 'rate', (o) => o.copyWith(rating: rating));
  Future<void> setNote(Book b, String note) =>
      _say(b, 'note', (o) => o.copyWith(note: note.trim()));

  Future<void> _say(Book b, String what, Opinion Function(Opinion) next) async {
    _opinions[b.id] = next(_opinions[b.id] ?? Opinion(updated: DateTime(1970)));
    _outbox.removeWhere((o) => o['book'] == b.id && o['do'] == what);
    final job = <String, dynamic>{'do': what, 'book': b.id};
    _outbox.add(job);
    _state.soon();
    notifyListeners();
    final o = _opinions[b.id]!, s = serverOf(b);
    if (await _send(
      b,
      () => what == 'rate' ? s!.rate(b, o.rating) : s!.saveNote(b, o.note),
    )) {
      _outbox.remove(job);
      _state.soon();
    }
  }

  /// Forgets how far someone read or listened, here and on the server.
  Future<void> forget(Book b, {bool text = true, bool audio = true}) async {
    final p = _places[b.id];
    final all = (text || !b.readable) && (audio || !b.audio);
    if (all || p == null) {
      _places.remove(b.id);
      final o = _opinions[b.id]?.withStatus(null);
      o == null || o.isEmpty ? _opinions.remove(b.id) : _opinions[b.id] = o;
    } else {
      _places[b.id] = Place(
        seconds: audio ? 0 : p.seconds,
        heard: audio ? 0 : p.heard,
        read: text ? 0 : p.read,
        cfi: text ? null : p.cfi,
        page: text ? null : p.page,
        updated: DateTime.now(),
      );
    }
    _unsent.remove(b.id);
    _unsentStatus.remove(b.id);
    final job = <String, dynamic>{
      'do': 'forget',
      'book': b.id,
      'text': text && b.readable,
      'audio': audio && b.audio,
    };
    _outbox.add(job);
    _state.soon();
    notifyListeners();
    if (await _send(
      b,
      () => serverOf(b)!
          .forget(b, text: job['text'] as bool, audio: job['audio'] as bool),
    )) {
      _outbox.remove(job);
      _state.soon();
    }
  }

  /// The place to open a book at: the newest of the server's and this device's.
  Future<Place?> newestPlace(Book b) async {
    final mine = _places[b.id], s = serverOf(b);
    if (s == null || _unsent.contains(b.id)) return mine;
    try {
      final theirs = await s.place(b).timeout(const Duration(seconds: 4));
      if (theirs == null) return mine;
      if (mine != null &&
          (!theirs.updated.isAfter(mine.updated) ||
              (theirs.cfi == null && (mine.read - theirs.read).abs() < .002))) {
        return mine;
      }
      final next = theirs.copyWith(
        seconds: theirs.seconds > 0 ? null : mine?.seconds,
        heard: theirs.heard > 0 ? null : mine?.heard,
        finished: mine?.finished,
        finishedAt: mine?.finishedAt,
        updated: theirs.updated,
      );
      _places[b.id] = next;
      _state.soon();
      return next;
    } on Exception {
      return mine;
    }
  }

  // Marks

  Future<void> refreshMarks(Book b) async {
    final s = serverOf(b);
    if (s == null) return;
    try {
      _takeMarks(b.id, await s.marks(b));
      _state.soon();
      notifyListeners();
    } on Exception {
      // The ones on the device do.
    }
  }

  /// Takes over the server's marks of a book, or only its highlights.
  void _takeMarks(String book, List<Mark> theirs, {bool highlights = false}) {
    final waiting = {
      for (final o in _outbox)
        if (o['book'] == book && o['mark'] != null) (o['mark'] as Json)['id'],
    };
    final known = {for (final m in marks(book)) m.remote: m};
    _marks[book] = [
      // Marks the server has no place for, or has not heard of yet.
      for (final m in marks(book))
        if (m.remote == null ||
            waiting.contains(m.id) ||
            highlights && !m.isHighlight)
          m,
      for (final m in theirs)
        if (!waiting.contains(known[m.remote]?.id ?? m.id))
          _joined(m, known[m.remote]),
    ];
  }

  /// The server's version, with what only this device knows.
  static Mark _joined(Mark theirs, Mark? mine) => mine == null
      ? theirs
      : Mark(
          id: mine.id,
          book: theirs.book,
          seconds: theirs.seconds,
          cfi: theirs.cfi,
          page: theirs.page ?? mine.page,
          text: theirs.text,
          note: theirs.note,
          color: theirs.color,
          chapter: theirs.chapter.isEmpty ? mine.chapter : theirs.chapter,
          fraction: mine.fraction,
          created: mine.created,
          remote: theirs.remote,
        );

  void _replace(Mark m) {
    _marks[m.book] = [for (final x in marks(m.book)) x.id == m.id ? m : x];
    _state.soon();
    notifyListeners();
  }

  void _owe(String what, Book b, Mark m) {
    if (what == 'remove') {
      _outbox.removeWhere((o) => (o['mark'] as Json?)?['id'] == m.id);
      if (m.remote == null) return;
    }
    _outbox.add({'do': what, 'book': b.id, 'mark': m.toJson()});
    _state.soon();
  }

  Future<void> addMark(Book b, Mark m) async {
    _marks[b.id] = [...marks(b.id), m];
    _state.soon();
    notifyListeners();
    String? remote;
    if (!await _send(
      b,
      () async => remote = await serverOf(b)!.addMark(b, m),
    )) {
      _owe('add', b, m);
    } else if (remote != null) {
      _replace(m.copyWith(remote: remote));
    }
  }

  Future<void> changeMark(Book b, Mark m) async {
    _replace(m);
    if (m.remote == null) return; // goes along when it is added
    if (!await _send(b, () => serverOf(b)!.updateMark(b, m))) {
      _owe('change', b, m);
    }
  }

  Future<void> removeMark(Book b, Mark m) async {
    _marks[b.id] = [
      for (final x in marks(b.id))
        if (x.id != m.id) x,
    ];
    _state.soon();
    notifyListeners();
    if (m.remote == null) return _owe('remove', b, m);
    if (!await _send(b, () => serverOf(b)!.removeMark(b, m))) {
      _owe('remove', b, m);
    }
  }

  /// Books like this one: what the server says, or else what has the most
  /// genres and tags in common.
  Future<List<Book>> similar(Book b) async {
    final theirs = await desk(b)?.similar(b);
    if (theirs != null) return [for (final id in theirs) ?book(id)];
    final of = {...b.genres, ...b.tags};
    final found = <(Book, int)>[
      for (final x in books)
        if (x.id != b.id &&
            x.audio == b.audio &&
            (b.series.isEmpty || x.series != b.series))
          (
            x,
            of.intersection({...x.genres, ...x.tags}).length * 2 +
                (x.narrator.isNotEmpty && x.narrator == b.narrator ? 1 : 0),
          ),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return [
      for (final (x, n) in found.take(15))
        if (n > 0) x,
    ];
  }

  // Changing the books on a server

  Desk? desk(Book b) => serverOf(b)?.desk;

  /// Saves corrections on the server, and shows them here at once.
  Future<void> correct(Book b, Details was, Details now) async {
    await desk(b)!.save(b, was, now);
    final j = (book(b.id) ?? b).toJson()
      ..removeWhere((k, _) => const {'st', 'au', 'n', 's', 'si'}.contains(k))
      ..removeWhere(
        (k, _) => const {'d', 'g', 'tg', 'p', 'y', 'la'}.contains(k),
      );
    _books[b.account]?[b.id] = Book.fromJson({
      ...j,
      't': now.title,
      'st': now.subtitle,
      'au': now.authors.join(', '),
      'n': now.narrators.join(', '),
      's': now.series,
      'si': now.seriesIndex,
      'd': now.description,
      'g': now.genres,
      'tg': now.tags,
      'p': now.publisher,
      'y': int.tryParse(now.year) ?? 0,
      'la': now.language,
    });
    notifyListeners();
    await _saveBooks(b.account);
  }

  Future<void> useCover(Book b, String url) async {
    final version = await desk(b)!.useCover(b, url);
    final now = book(b.id);
    if (now == null) return;
    _books[b.account]![b.id] = Book.fromJson({...now.toJson(), 'c': version});
    notifyListeners();
    await _saveBooks(b.account);
  }

  void _drop(String id) {
    _places.remove(id);
    _opinions.remove(id);
    _marks.remove(id);
    _unsent.remove(id);
    _unsentStatus.remove(id);
    _outbox.removeWhere((o) => o['book'] == id);
    shelves = [
      for (final s in shelves)
        s.books.contains(id) ? s.copyWith(books: [...s.books]..remove(id)) : s,
    ];
    _state.soon();
  }

  // Files

  /// The file to read, fetched when it is not here yet.
  Future<String?> textFile(Book b) async {
    final key = 'text:${b.id}';
    if (!downloads.has(key) && !await fetchText(b)) return null;
    return downloads[key]!.files.first;
  }

  Future<bool> fetchText(Book b) =>
      downloads.add('text:${b.id}', (onProgress, cancel) async {
        final (url, headers) = await serverOf(b)!.readable(b);
        final name = 'books/${fileName(b.id)}.${b.format}';
        final size = await files.fetch(
          name,
          client,
          url,
          headers,
          onProgress: (got, total) => onProgress(total > 0 ? got / total : 0),
          cancel: cancel,
        );
        return Kept([name], size);
      });

  /// Keeps an audiobook on the device, all its files.
  Future<bool> fetchAudio(Book b) => downloads.add('audio:${b.id}', (
    onProgress,
    cancel,
  ) async {
    final server = serverOf(b)!;
    final r = (await server.listen(b)).recording;
    final names = <String>[];
    var size = 0;
    try {
      for (final t in r.tracks) {
        final name =
            'audio/${fileName(b.id)}-${names.length}.${_extension(t.mime)}';
        // The address may carry a token of its own.
        size += await files.fetch(
          name,
          client,
          Uri.parse(t.url),
          server is BookOrbit ? await server.api.freshHeaders() : agentHeader,
          onProgress: (got, total) => onProgress(
            r.duration <= 0 || total <= 0
                ? 0
                : (t.start + t.duration * got / total) / r.duration,
          ),
          cancel: cancel,
        );
        names.add(name);
      }
    } catch (_) {
      for (final n in names) {
        await files.remove(n);
      }
      rethrow;
    }
    return Kept(names, size, info: r.toJson());
  });

  static String _extension(String mime) => switch (mime.split('/').last) {
    'mpeg' || 'mp3' => 'mp3',
    'flac' || 'x-flac' => 'flac',
    'ogg' => 'ogg',
    'opus' => 'opus',
    'aac' => 'aac',
    _ => 'm4a',
  };

  Future<void> removeDownloads(Book b) async {
    await downloads.remove('audio:${b.id}');
    if (b.account != Account.device.id) {
      await downloads.remove('text:${b.id}');
    }
  }

  // Books opened from this device

  Future<Book> addLocal(Book b, Uint8List bytes, Uint8List? cover) async {
    final name = 'books/${fileName(b.id)}.${b.format}';
    await files.put(name, bytes);
    // Not under covers/, which the system may clear: there is no server to ask.
    if (cover != null) await files.put('art/${b.cover}', cover);
    await downloads.add(
      'text:${b.id}',
      (_, _) async => Kept([name], bytes.length),
    );
    (_books[Account.device.id] ??= {})[b.id] = b;
    await _saveLocal();
    notifyListeners();
    return b;
  }

  Future<void> removeLocal(Book b) async {
    _books[Account.device.id]?.remove(b.id);
    _drop(b.id);
    await downloads.remove('text:${b.id}');
    if (b.cover != null) await files.remove('art/${b.cover}');
    await _saveLocal();
    notifyListeners();
  }

  Future<void> _saveLocal() => _saveBooks(Account.device.id);

  Future<void> flush() async {
    await _state.flush();
    await _account.flush();
  }
}
