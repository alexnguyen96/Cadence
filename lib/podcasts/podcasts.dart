import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/again.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/downloads.dart';
import '../data/files.dart';
import '../data/library.dart';
import '../data/saver.dart';
import '../data/secrets.dart';
import '../data/settings.dart';
import '../data/storage.dart';
import '../servers/api.dart';
import '../servers/audiobookshelf.dart';
import '../servers/server.dart';
import 'ads/check.dart';
import 'ads/sponsor.dart';
import 'archive_rules.dart';
import 'choices.dart';
import 'directory.dart';
import 'effects.dart';
import 'feed.dart';
import 'models.dart';
import 'pocketcasts.dart';

part 'account.dart';
part 'audio.dart';

/// A show with its episodes, newest first, as last fetched.
class ShowPage {
  ShowPage(this.show, this.episodes, {this.etag});
  factory ShowPage.fromJson(Json j) => ShowPage(
    Show.fromJson(j['show'] as Json),
    [for (final e in j['episodes'] as List) Episode.fromJson(e as Json)],
    etag: j['etag'] as String?,
  );
  final Show show;
  final List<Episode> episodes;
  final String? etag;
  Json toJson() => {'show': show, 'episodes': episodes, 'etag': ?etag};
}

int _ms() => DateTime.now().millisecondsSinceEpoch;

/// Shows followed through their feeds, through Pocket Casts and on
/// Audiobookshelf, and what was heard of them.
class Podcasts extends ChangeNotifier {
  Podcasts({
    required this.storage,
    required this.secrets,
    required this.client,
    required this.files,
    required this.settings,
    required this.downloads,
    required this.library,
  }) : directory = Directory(client),
       checker = AdChecker(client, files, storage, secrets) {
    downloads.addListener(_onDownloads);
  }

  final Storage storage;
  final SecretStore secrets;
  final http.Client client;
  final LocalFiles files;
  final Settings settings;
  final Downloads downloads;
  final Library library;
  final Directory directory;
  final AdChecker checker;
  late PocketCasts pocketCasts = PocketCasts(client, null);
  String? account;
  Membership membership = const Membership();

  // Followed shows, by title, and all shows by id
  List<Show> _shows = [];
  final _others = <String, Show>{};
  Map<String, Show> _followed = {};
  final _prefs = <String, ShowPrefs>{};
  List<Folder> _folders = [];

  final _states = <String, EpisodeState>{};
  List<String> _upNext = [];

  /// Episodes by id: those of the pages in memory and those a list names.
  final _known = <String, Episode>{};
  final _pages = <String, ShowPage>{};
  final _notes = <String, Map<String, Episode Function(Episode)>>{};

  /// Follows and unfollows that Pocket Casts has not heard of, with their time.
  final _newFollows = <String, int>{};
  List<Json> _lineChanges = [], _historyChanges = [];
  int _since = 0, _lineStamp = 0, _historyStamp = 0;

  bool refreshing = false;

  /// False until every show's episodes were read from the disk.
  bool isReady = false;

  /// What is wrong with Pocket Casts, until it answers properly again.
  String? problem;

  /// Whether it did not answer. It is asked again before long.
  bool unreachable = false;

  /// When it last answered.
  DateTime? heardFrom;
  late final _again = Again(() => refresh(again: true));

  /// `Bringing your shows, 12 of 40`, while it takes long.
  String? step;

  /// What a check for ads is doing, by episode.
  final steps = <String, String>{};

  /// What is known of episodes that were streamed, by episode.
  final streamed = <String, AdReport>{};

  /// What the player has open; it knows its own place best.
  String? nowPlaying;

  /// Tells the player that its episode was moved on another device.
  void Function(String episode, double seconds)? onMoved;

  /// Tells of new episodes, for a notification.
  void Function(List<(Show, Episode)>)? onNew;

  /// Whether the network costs money right now.
  Future<bool> Function() isMetered = () async => false;

  /// Grows with everything that can change what a list shows.
  int _turn = 0;

  late final _saver = Saver(storage, 'podcasts', _toJson);

  /// States that changed since the big document was written.
  final _recent = <String>{};
  late final _stateSaver = Saver(storage, 'heard-new', () {
    return {for (final id in _recent) id: _states[id] ?? const EpisodeState()};
  });

  // Keeping it all

  Json _toJson() {
    final named = {
      ..._upNext,
      for (final e in history.take(300)) e.id,
      for (final e in _states.entries)
        if (e.value.starred || e.value.isPartly) e.key,
      for (final k in [...downloads.keys, ...downloads.unfinished])
        if (k.startsWith('episode:')) k.substring(8),
    };
    // The pages of followed shows are kept by themselves.
    final pool = [for (final id in named) ?_known[id]];
    final used = {for (final e in pool) e.show};
    _others.removeWhere((id, _) => !used.contains(id));
    return {
      'shows': _shows,
      'others': _others.values.toList(),
      'prefs': {
        for (final e in _prefs.entries)
          if (_followed.containsKey(e.key)) e.key: e.value,
      },
      'folders': _folders,
      'upNext': _upNext,
      'pool': pool,
      'account': account,
      'paid': membership.paid,
      'tier': membership.tier,
      'follows': _newFollows,
      'line': _lineChanges,
      'history': _historyChanges,
      'stamps': [_since, _lineStamp, _historyStamp],
      'sharp': _sharp,
    };
  }

  Future<void> load() async {
    final text = await storage.read('podcasts');
    if (text != null) {
      final j = jsonDecode(text) as Json;
      List<T> list<T>(String key, T Function(Json) make) => [
        for (final x in j[key] as List? ?? const []) make(x as Json),
      ];
      _setShows(list('shows', Show.fromJson));
      for (final s in list('others', Show.fromJson)) {
        _others[s.id] = s;
      }
      (j['prefs'] as Json? ?? const {}).forEach(
        (k, v) => _prefs[k] = ShowPrefs.fromJson(v as Json),
      );
      _folders = list('folders', Folder.fromJson);
      _upNext = (j['upNext'] as List).cast<String>();
      for (final e in list('pool', Episode.fromJson)) {
        _known[e.id] = e;
      }
      account = j['account'] as String?;
      membership = Membership(
        paid: j['paid'] as bool? ?? false,
        tier: j['tier'] as String? ?? '',
      );
      _newFollows.addAll((j['follows'] as Json? ?? const {}).cast());
      _sharp.addAll((j['sharp'] as Json? ?? const {}).cast());
      _lineChanges = list('line', (x) => x);
      _historyChanges = list('history', (x) => x);
      if (j['stamps'] case [final int a, final int b, final int c, ...]) {
        _since = a;
        _lineStamp = b;
        _historyStamp = c;
      }
      // Where the first version kept them.
      _readStates(j['states'] as Json?);
    }
    for (final name in const ['heard', 'heard-new']) {
      final t = await storage.read(name);
      if (t != null) _readStates(jsonDecode(t) as Json);
    }
    // Earlier versions counted the time spent listening.
    await storage.delete('stats');
    final session = await secrets.read('pocketcasts');
    if (session != null) {
      _connect(Session.fromJson(jsonDecode(session) as Json));
    }
    _touched();
    unawaited(_readPages());
  }

  void _readStates(Json? j) =>
      j?.forEach((k, v) => _states[k] = EpisodeState.fromJson(v as Json));

  /// Reads every followed show's episodes, a few shows at a time.
  Future<void> _readPages() async {
    final ids = [
      for (final s in _shows)
        if (!_pages.containsKey(s.id)) s.id,
    ];
    const atOnce = kIsWeb ? 1 : 8;
    for (var i = 0; i < ids.length; i += atOnce) {
      final texts = [
        for (final id in ids.skip(i).take(atOnce))
          ?await storage.read('show-${fileName(id)}'),
      ];
      for (final page in await compute(_readAll, texts)) {
        _pages.putIfAbsent(page.show.id, () {
          _learn(page);
          return page;
        });
      }
    }
    isReady = true;
    _touched();
  }

  static List<ShowPage> _readAll(List<String> texts) => [
    for (final t in texts) ShowPage.fromJson(jsonDecode(t) as Json),
  ];

  void _learn(ShowPage page) {
    for (final e in page.episodes) {
      _known[e.id] = e;
    }
  }

  /// Something changed that lists show.
  void _touched() {
    _turn++;
    notifyListeners();
  }

  void _redraw() => notifyListeners();

  void _changed() {
    _saver.soon();
    _touched();
  }

  int _downloadChanges = 0;
  void _onDownloads() {
    if (_downloadChanges == downloads.changes) return;
    _downloadChanges = downloads.changes;
    _changed();
  }

  void _setState(String id, EpisodeState s) {
    _states[id] = s;
    _recent.add(id);
    if (_recent.length > 400) {
      _recent.clear();
      // The short document goes second: until then it repeats the long one.
      unawaited(
        storage
            .write('heard', jsonEncode(_states))
            .then((_) => _stateSaver.now()),
      );
    } else {
      _stateSaver.soon();
    }
  }

  Future<void> flush() async {
    await _saver.flush();
    await _stateSaver.flush();
    if (_hasNews) await syncSoon(now: true);
  }

  // Looking things up

  List<Show> get shows => _shows;
  void _setShows(List<Show> list) {
    _shows = list
      ..sort((a, b) => sortTitle(a.title).compareTo(sortTitle(b.title)));
    _followed = {for (final s in list) s.id: s};
  }

  Show? show(String id) => _followed[id] ?? _others[id] ?? _pages[id]?.show;
  bool follows(String id) => _followed.containsKey(id);
  bool followsShow(Show s) =>
      follows(s.id) || s.feed != null && _shows.any((x) => x.feed == s.feed);
  EpisodeState state(String episode) =>
      _states[episode] ?? const EpisodeState();
  Episode? episode(String id) => _known[id];
  ShowPrefs prefs(String show) => _prefs[show] ?? const ShowPrefs();

  List<Episode> _named(Iterable<String> ids) => [
    for (final id in ids) ?_known[id],
  ];
  List<Episode> get upNext => _named(_upNext);
  bool isQueued(String id) => _upNext.contains(id);
  bool isDownloaded(String id) => downloads.has('episode:$id');

  /// It is being downloaded, or its ads are looked for.
  bool isComing(String id) =>
      downloads.progress('episode:$id') != null || steps[id] != null;

  final _lists = <String, (int, List<Episode>)>{};

  /// A list that is only put together again after something changed.
  List<Episode> _cached(String key, List<Episode> Function() make) {
    final c = _lists[key];
    if (c != null && c.$1 == _turn) return c.$2;
    final list = make();
    _lists[key] = (_turn, list);
    return list;
  }

  List<Episode> get starred => _cached(
    'starred',
    () => _named([
      for (final e in _states.entries)
        if (e.value.starred) e.key,
    ])..sort((a, b) => b.published.compareTo(a.published)),
  );

  List<Episode> get history => _cached('history', () {
    final heard = [
      for (final e in _states.entries)
        if (e.value.heardAt case final at?) (e.key, at),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return _named([for (final (id, _) in heard) id]);
  });

  List<Episode> get downloaded => _cached(
    'downloads',
    () => _named([
      for (final k in downloads.keys)
        if (k.startsWith('episode:')) k.substring(8),
    ])..sort((a, b) => b.published.compareTo(a.published)),
  );

  /// Out within the last two weeks and not heard to the end, newest first.
  List<Episode> get fresh => _cached('fresh', () {
    final since = DateTime.now().subtract(const Duration(days: 14));
    return _pick((e, s) => !s.played && e.published.isAfter(since));
  });

  /// Begun and not finished, newest first.
  List<Episode> get begun =>
      _cached('begun', () => _pick((_, s) => s.isPartly));

  /// Of the followed shows, without what was put away.
  List<Episode> _pick(bool Function(Episode, EpisodeState) fits) => [
    for (final s in _shows)
      for (final e in _pages[s.id]?.episodes ?? const <Episode>[])
        if (state(e.id) case final at when !at.archived && fits(e, at)) e,
  ]..sort((a, b) => b.published.compareTo(a.published));

  /// The list named by a key such as `show:…`, for playing on from it.
  List<Episode> listOf(String key) {
    final [kind, ...rest] = key.split(':');
    final id = rest.join(':');
    return switch (kind) {
      'fresh' => fresh,
      'begun' => begun,
      'show' => shown(id),
      'starred' => starred,
      'downloads' => downloaded,
      _ => const [],
    };
  }

  /// What follows [e] in the list it was started from.
  Episode? after(Episode e, String key) {
    final list = listOf(key), at = list.indexWhere((x) => x.id == e.id);
    bool good(Episode x) =>
        x.id != e.id && !state(x.id).played && !state(x.id).archived;
    if (at < 0) return list.where(good).firstOrNull;
    // A show listed newest first goes on with the newer one.
    final id = key.startsWith('show:') ? key.substring(5) : null;
    if (id != null && prefs(id).order == EpisodeOrder.newest) {
      return list.take(at).toList().reversed.where(good).firstOrNull;
    }
    return list.skip(at + 1).where(good).firstOrNull;
  }

  // Shows and folders

  List<Folder> get folders => [
    for (final f in _folders)
      if (!f.gone) f,
  ];
  Folder? folder(String id) =>
      _folders.where((f) => f.id == id && !f.gone).firstOrNull;
  Folder? folderOf(Show s) => folder(prefs(s.id).folder);

  /// Shows and folders for the first page, in the chosen order.
  List<Object> get home => _ordered(settings.showOrder, [
    ...folders,
    for (final s in _shows)
      if (folderOf(s) == null) s,
  ]);

  List<Show> showsIn(Folder f) => _ordered(f.order, [
    for (final s in _shows)
      if (prefs(s.id).folder == f.id) s,
  ]).cast<Show>();

  static final _never = DateTime(1970);

  DateTime _latest(Show s) =>
      _pages[s.id]?.episodes.firstOrNull?.published ?? _never;

  List<Object> _ordered(ShowOrder order, List<Object> list) {
    String title(Object x) =>
        sortTitle(x is Show ? x.title : (x as Folder).name);
    List<Show> inside(Folder f) => [
      for (final s in _shows)
        if (prefs(s.id).folder == f.id) s,
    ];
    DateTime most(Object x, DateTime Function(Show) of) => x is Show
        ? of(x)
        : inside(x as Folder)
              .map(of)
              .fold(_never, (a, b) => b.isAfter(a) ? b : a);
    if (order == ShowOrder.played) {
      final heard = <String, DateTime>{};
      for (final e in history) {
        heard.putIfAbsent(e.show, () => state(e.id).heardAt!);
      }
      return list..sort((a, b) {
        DateTime of(Show s) => heard[s.id] ?? _never;
        final n = most(b, of).compareTo(most(a, of));
        return n != 0 ? n : title(a).compareTo(title(b));
      });
    }
    int place(Object x) =>
        x is Show ? prefs(x.id).position : (x as Folder).position;
    int added(Object x) => x is Show ? prefs(x.id).added : (x as Folder).added;
    return list..sort((a, b) {
      final n = switch (order) {
        ShowOrder.latest => most(b, _latest).compareTo(most(a, _latest)),
        ShowOrder.custom => place(a).compareTo(place(b)),
        ShowOrder.added => added(a).compareTo(added(b)),
        _ => 0,
      };
      return n != 0 ? n : title(a).compareTo(title(b));
    });
  }

  /// Puts shows and folders in an order of their own.
  void arrange(List<Object> list, {Folder? within}) {
    final at = _ms();
    for (final (i, x) in list.indexed) {
      if (x is Show) {
        _prefs[x.id] = prefs(x.id).put(Pref.position, i, at: at);
      } else if (x is Folder) {
        _replaceFolder(x.copyWith(position: i, dirty: at));
      }
    }
    if (within == null) {
      settings.showOrder = ShowOrder.custom;
    } else {
      _replaceFolder(folder(within.id)!.copyWith(order: ShowOrder.custom));
    }
    _changed();
    syncSoon();
  }

  void _replaceFolder(Folder f) => _folders = [
    for (final x in _folders)
      if (x.id != f.id) x,
    f,
  ];

  void saveFolder(Folder f, [Iterable<String>? shows]) {
    final at = _ms();
    _replaceFolder(f.copyWith(dirty: at));
    if (shows != null) {
      final inside = shows.toSet();
      for (final s in _shows) {
        final now = prefs(s.id).folder;
        final next = inside.contains(s.id)
            ? f.id
            : now == f.id
            ? ''
            : now;
        if (next != now) {
          _prefs[s.id] = prefs(s.id).put(Pref.folder, next, at: at);
        }
      }
    }
    _changed();
    syncSoon();
  }

  void deleteFolder(Folder f) => saveFolder(f.copyWith(gone: true), const []);

  void moveTo(Show s, Folder? f) => choose(s.id, Pref.folder, f?.id ?? '');

  void choose(String show, Pref p, Object v) {
    if (prefs(show)[p] == v) return;
    _prefs[show] = prefs(show).put(p, v, at: _ms());
    if (p == Pref.download && v == true) unawaited(keepOffline());
    _changed();
    syncSoon();
  }

  Map<String, int> _unplayed = const {};
  int _unplayedAt = -1;

  /// How many episodes of a show wait, or with [Badges.latest] whether its
  /// newest does.
  int badge(Show s) {
    if (settings.badges == Badges.off) return 0;
    if (settings.badges == Badges.latest) {
      final e = _pages[s.id]?.episodes.firstOrNull;
      return e == null || state(e.id).played || state(e.id).archived ? 0 : 1;
    }
    if (_unplayedAt != _turn) {
      _unplayedAt = _turn;
      _unplayed = {
        for (final s in _shows)
          s.id: [
            for (final e in _pages[s.id]?.episodes ?? const <Episode>[])
              if (state(e.id) case final x when !x.played && !x.archived) e,
          ].length,
      };
    }
    return _unplayed[s.id] ?? 0;
  }

  /// All that is known of a show's episodes, newest first.
  List<Episode> known(String show) => _pages[show]?.episodes ?? const [];

  /// A show's episodes in its own order, without what was put away.
  List<Episode> shown(String show) => _cached('show:$show', () {
    final p = prefs(show);
    return sorted([
      for (final e in _pages[show]?.episodes ?? const <Episode>[])
        if (p.showArchived || !state(e.id).archived) e,
    ], p.order);
  });

  static List<Episode> sorted(List<Episode> list, EpisodeOrder order) {
    int serial(Episode e) => e.season * 100000 + e.number;
    return switch (order) {
      EpisodeOrder.newest => list,
      EpisodeOrder.oldest => list.reversed.toList(),
      EpisodeOrder.shortest =>
        list..sort((a, b) => a.duration.compareTo(b.duration)),
      EpisodeOrder.longest =>
        list..sort((a, b) => b.duration.compareTo(a.duration)),
      EpisodeOrder.titleUp =>
        list..sort((a, b) => sortTitle(a.title).compareTo(sortTitle(b.title))),
      EpisodeOrder.titleDown =>
        list..sort((a, b) => sortTitle(b.title).compareTo(sortTitle(a.title))),
      EpisodeOrder.serial =>
        list..sort((a, b) => serial(a).compareTo(serial(b))),
    };
  }

  /// Better pictures than Pocket Casts has, by show. Empty where none was
  /// found.
  final _sharp = <String, String>{};
  final _sharpening = <String>{};

  /// Looks for the picture of a show as its makers gave it out, once.
  Future<void> sharpen(Show? s) async {
    if (s == null ||
        s.source != ShowSource.pocketcasts ||
        s.id == PocketCasts.filesShow ||
        _sharp.containsKey(s.id) ||
        !_sharpening.add(s.id)) {
      return;
    }
    try {
      _sharp[s.id] = await directory.picture(s) ?? '';
      _changed();
    } on Exception {
      // Another time.
    } finally {
      _sharpening.remove(s.id);
    }
  }

  /// The art of an episode, or else of its show. [large] is for a picture that
  /// fills a phone's screen.
  CoverSource? art(Show? s, [Episode? e, bool large = false]) {
    if (s?.source == ShowSource.server) {
      final [_, account, item] = s!.id.split(':');
      final server = library.servers[account];
      return server is Audiobookshelf
          ? server.coverOf(item, s.art ?? '0', true)
          : null;
    }
    var url =
        e?.art ??
        // Older versions kept the address of a smaller one.
        (s?.source == ShowSource.pocketcasts && s?.art != null
            ? PocketCasts.art(s!.id)
            : s?.art);
    if (large && (e?.art ?? '').isEmpty) {
      final sharp = _sharp[s?.id] ?? '';
      url = sharp.isNotEmpty ? sharp : Directory.large(url ?? '');
    }
    return url == null || url.isEmpty ? null : CoverSource(url, url);
  }

  // Fetching shows

  /// A show's episodes: those kept, or else fetched.
  Future<ShowPage> page(Show s, {bool fresh = false}) async {
    final known = _pages[s.id] ?? await _stored(s.id);
    if (known != null && !fresh) return known;
    return _fetch(s, known);
  }

  ShowPage? pageNow(String show) => _pages[show];

  Future<ShowPage?> _stored(String id) async {
    if (!follows(id)) return null;
    final text = await storage.read('show-${fileName(id)}');
    if (text == null) return null;
    final [page] = await compute(_readAll, [text]);
    _learn(page);
    return _pages[id] = page;
  }

  static const _most = 3000;

  Future<ShowPage> _fetch(Show s, ShowPage? known) async {
    final ShowPage page;
    switch (s.source) {
      case ShowSource.pocketcasts:
        final got = await pocketCasts.full(
          s.id,
          etag: kIsWeb ? null : known?.etag,
        );
        if (got == null) return known!;
        final (show, episodes, etag) = got;
        page = ShowPage(show, episodes.take(_most).toList(), etag: etag);
      case ShowSource.server:
        page = await _fromServer(s);
      case ShowSource.feed:
        final fetched = await _fromFeed(s, known);
        if (fetched == null) return known!;
        page = fetched;
    }
    // Shows whose notes come along keep them apart, out of memory.
    if (page.episodes.any((e) => e.notes.isNotEmpty)) {
      await storage.write(
        'notes-${fileName(s.id)}',
        jsonEncode({for (final e in page.episodes) e.id: e}),
      );
      _notes.remove(s.id);
    }
    final bare = ShowPage(page.show, [
      for (final e in page.episodes) _bare(e),
    ], etag: page.etag);
    _pages[s.id] = bare;
    _learn(bare);
    if (follows(s.id)) {
      _setShows([for (final x in _shows) x.id == s.id ? bare.show : x]);
      unawaited(storage.write('show-${fileName(s.id)}', jsonEncode(bare)));
      if (known != null) _onNewEpisodes(s, known, bare);
    }
    _touched();
    return bare;
  }

  static Episode _bare(Episode e) => e.notes.isEmpty ? e : e.withoutNotes();

  Future<ShowPage?> _fromFeed(Show s, ShowPage? known) async {
    final http.Response r;
    try {
      r = await client
          .get(
            Uri.parse(s.feed!),
            headers: {
              ...agentHeader,
              if (!kIsWeb) 'If-None-Match': ?known?.etag,
            },
          )
          .timeout(const Duration(seconds: 30));
    } on Exception {
      throw ServerException(
        kIsWeb
            ? 'This feed cannot be read in a browser. See Web in the README '
                  'for the small server that helps.'
            : 'The feed of ${s.title.isEmpty ? 'this show' : s.title} cannot '
                  'be reached.',
      );
    }
    if (r.statusCode == 304 && known != null) return null;
    if (r.statusCode != 200) {
      throw ServerException(
        'The feed answered ${r.statusCode}.',
        status: r.statusCode,
      );
    }
    final (show, episodes) = await compute(_readFeed, (
      utf8.decode(r.bodyBytes, allowMalformed: true),
      s.feed!,
    ));
    return ShowPage(
      show,
      episodes.take(_most).toList(),
      etag: r.headers['etag'],
    );
  }

  static (Show, List<Episode>) _readFeed((String, String) input) =>
      parseFeed(input.$1, input.$2);

  Future<ShowPage> _fromServer(Show s) async {
    final [_, account, item] = s.id.split(':');
    final server = library.servers[account];
    if (server is! Audiobookshelf) {
      throw const ServerException('Not signed in to that server.');
    }
    final j = await server.item(item);
    final media = j['media'] as Json;
    return ShowPage(
      serverShow(account, j),
      [
        for (final e in (media['episodes'] as List? ?? const []).cast<Json>())
          Episode(
            id: e['id'] as String,
            show: s.id,
            title: e['title'] as String? ?? '',
            url: 'server',
            published: switch (e['publishedAt']) {
              final int at => DateTime.fromMillisecondsSinceEpoch(at),
              _ => parseDate(e['pubDate'] as String? ?? '') ?? DateTime(1970),
            },
            notes: e['description'] as String? ?? '',
            duration:
                ((e['duration'] ?? (e['audioFile'] as Json?)?['duration'])
                        as num?)
                    ?.toDouble() ??
                0,
            size: (e['size'] as num?)?.toInt() ?? 0,
            mime: (e['audioFile'] as Json?)?['mimeType'] as String? ?? '',
            season: int.tryParse('${e['season'] ?? ''}') ?? 0,
            number: int.tryParse('${e['episode'] ?? ''}') ?? 0,
          ),
      ]..sort((a, b) => b.published.compareTo(a.published)),
    );
  }

  static Show serverShow(String account, Json item) {
    final m = (item['media'] as Json)['metadata'] as Json;
    return Show(
      id: 'abs:$account:${item['id']}',
      source: ShowSource.server,
      title: m['title'] as String? ?? '',
      author: m['author'] as String? ?? '',
      about: m['description'] as String? ?? '',
      art: '${item['updatedAt'] ?? 0}',
      feed: m['feedUrl'] as String?,
      account: account,
    );
  }

  /// An episode with its notes, chapters and transcripts.
  Future<Episode> full(Episode e) async {
    if (e.notes.isNotEmpty) return e;
    final s = show(e.show);
    try {
      var notes = _notes[e.show];
      if (notes == null) {
        if (s == null || s.source == ShowSource.pocketcasts) {
          notes = await pocketCasts.notes(e.show);
        } else {
          final name = 'notes-${fileName(e.show)}';
          var text = await storage.read(name);
          if (text == null) {
            await _fetch(s, null);
            text = await storage.read(name);
          }
          notes = {
            for (final x in (jsonDecode(text ?? '{}') as Json).entries)
              x.key: (_) => Episode.fromJson(x.value as Json),
          };
        }
        _notes[e.show] = notes;
      }
      return notes[e.id]?.call(e) ?? e;
    } on Exception {
      return e;
    }
  }

  /// Keeps an episode that a list is about to name.
  void _remember(Episode e) {
    _known.putIfAbsent(e.id, () => _bare(e));
    if (!follows(e.show)) {
      final s = show(e.show);
      if (s != null) _others[s.id] = s;
    }
  }

  /// Names a show that is not followed, for what lists its episodes.
  void meet(Show s, [Episode? e]) {
    if (show(s.id) == null) _others[s.id] = s;
    if (e != null) _remember(e);
  }

  // Following

  Future<void> follow(Show s) async {
    var target = s;
    if (pocketCasts.isSignedIn && s.source == ShowSource.feed) {
      target = await _onPocketCasts(s) ?? s;
    }
    if (!follows(target.id)) _add(target);
    _changed();
    final page = await _fetch(target, null);
    if (prefs(target.id).download) {
      page.episodes.take(1).forEach((e) => unawaited(download(e)));
    }
    _changed();
    syncSoon();
  }

  void _add(Show s) {
    _setShows([..._shows, s]);
    final at = _ms();
    _prefs[s.id] = const ShowPrefs()
        .put(Pref.added, at)
        .put(Pref.position, _shows.length);
    if (s.source == ShowSource.pocketcasts) _newFollows[s.id] = at;
  }

  void unfollow(Show s) {
    final gone = _followed[s.id];
    if (gone == null) return;
    _setShows([
      for (final x in _shows)
        if (x.id != s.id) x,
    ]);
    _others[s.id] = gone;
    _prefs.remove(s.id);
    if (s.source == ShowSource.pocketcasts) _newFollows[s.id] = _ms();
    _changed();
    unawaited(storage.delete('show-${fileName(s.id)}'));
    syncSoon();
  }

  /// The show at a feed's address.
  Future<Show> fromFeed(String address) async {
    final url = cleanAddress(
      address.replaceFirst(RegExp('^(feed|pcast)://'), 'https://'),
    );
    final s = Show(
      id: hashId(url),
      source: ShowSource.feed,
      title: '',
      feed: url,
    );
    try {
      return (await _fetch(s, null)).show;
    } on FormatException catch (e) {
      throw ServerException(e.message);
    }
  }

  /// Follows every show of an OPML file and returns how many were added.
  Future<int> importOpml(String source) async {
    final added = [
      for (final f in parseOpml(source))
        if (!_shows.any((s) => s.feed == f.url))
          Show(
            id: hashId(f.url),
            source: ShowSource.feed,
            title: f.title,
            feed: f.url,
          ),
    ];
    if (added.isEmpty) return 0;
    for (final (i, s) in added.indexed) {
      step = 'Adding ${s.title}, ${i + 1} of ${added.length}';
      notifyListeners();
      final theirs = pocketCasts.isSignedIn ? await _onPocketCasts(s) : null;
      if (!follows((theirs ?? s).id)) _add(theirs ?? s);
    }
    step = null;
    _changed();
    syncSoon();
    unawaited(refresh());
    return added.length;
  }

  /// Shows and episodes that fit some words.
  Future<(List<Show>, List<(Episode, Show)>)> search(String term) async {
    try {
      return await pocketCasts.search(term);
    } on ServerException {
      return (await directory.search(term), const <(Episode, Show)>[]);
    }
  }

  // Refreshing

  /// Looks for what is new everywhere. When it is only [again] about Pocket
  /// Casts, which did not answer, the feeds wait until it does.
  Future<void> refresh({bool again = false}) async {
    if (refreshing) return;
    refreshing = true;
    notifyListeners();
    try {
      if (!again) await _fromServers();
      var latest = const <String, String>{};
      if (pocketCasts.isSignedIn) {
        try {
          latest = await _syncAll();
          _answered();
        } on ServerException catch (e) {
          // The feeds have their own servers.
          _failed(e);
          if (again) return;
        }
      }
      final queue = [
        for (final s in _shows.reversed)
          // The account knows which shows have something new.
          if (_pages[s.id] == null ||
              latest[s.id] == null ||
              _known[latest[s.id]] == null)
            s,
      ];
      await Future.wait([
        for (var i = 0; i < 6; i++)
          Future(() async {
            while (queue.isNotEmpty) {
              final s = queue.removeLast();
              try {
                await _fetch(s, _pages[s.id] ?? await _stored(s.id));
              } catch (e) {
                debugPrint('${s.title}: $e');
              }
            }
          }),
      ]);
    } finally {
      refreshing = false;
      step = null;
      _changed();
    }
    _tellNew();
    tidy();
    unawaited(keepOffline());
  }

  void _answered() {
    problem = null;
    unreachable = false;
    heardFrom = DateTime.now();
    _again.done();
  }

  void _failed(ServerException e) {
    debugPrint('Pocket Casts: $e');
    // Signed out meanwhile.
    if (!pocketCasts.isSignedIn) return;
    problem = e.isSignedOut
        ? 'Pocket Casts wants you to sign in again.'
        : e.message;
    unreachable = e.isOffline || e.status >= 500;
    if (unreachable) _again.later();
  }

  /// Asks Pocket Casts once more, at once, if it did not answer.
  void tryAgain() {
    _again.wake();
    if (unreachable) unawaited(refresh(again: true));
  }

  /// While nobody looks, nothing is tried.
  void rest() => _again.rest();

  final _arrived = <(Show, Episode)>[];

  void _onNewEpisodes(Show s, ShowPage before, ShowPage now) {
    if (before.episodes.isEmpty) return;
    final had = {for (final e in before.episodes) e.id};
    final since = before.episodes.first.published.subtract(
      const Duration(days: 1),
    );
    final fresh = [
      for (final e in now.episodes)
        if (!had.contains(e.id) &&
            e.published.isAfter(since) &&
            !state(e.id).played &&
            !state(e.id).archived)
          e,
    ];
    final p = prefs(s.id);
    // The oldest goes first, so that they end up in their order.
    for (final e in fresh.reversed) {
      if (p.queue && !isQueued(e.id)) {
        queue(e, p.queueFirst ? 'next' : 'last');
      }
      if (p.download) unawaited(_downloadIfFree(e));
    }
    if (p.notify) _arrived.addAll([for (final e in fresh) (s, e)]);
  }

  void _tellNew() {
    if (_arrived.isEmpty) return;
    if (settings.notify) onNew?.call([..._arrived]);
    _arrived.clear();
  }

  /// The podcasts on Audiobookshelf are followed by being there.
  Future<void> _fromServers() async {
    for (final server in library.servers.values) {
      if (server is! Audiobookshelf) continue;
      final id = server.account.id;
      try {
        final theirs = [
          for (final item in await server.podcasts()) serverShow(id, item),
        ];
        _setShows([
          for (final s in _shows)
            if (s.account != id) s,
          ...theirs,
        ]);
        for (final s in theirs) {
          _prefs[s.id] ??= const ShowPrefs().put(Pref.added, _ms());
        }
        final places = theirs.isEmpty
            ? const <String, Place>{}
            : await server.episodePlaces();
        places.forEach((episode, p) {
          final mine = state(episode);
          if (mine.heardAt != null && !p.updated.isAfter(mine.heardAt!)) return;
          _setState(
            episode,
            mine.copyWith(
              seconds: p.seconds,
              played: p.finished,
              heardAt: p.updated,
            ),
          );
        });
      } on ServerException {
        // Its shows stay as they were.
      }
    }
    // Those of a server that only wants its password again stay.
    final accounts = {null, for (final a in library.accounts) a.id};
    _setShows([
      for (final s in _shows)
        if (accounts.contains(s.account)) s,
    ]);
  }

  // Up Next

  bool _theirs(Episode e) =>
      (show(e.show)?.source ?? ShowSource.pocketcasts) ==
          ShowSource.pocketcasts &&
      PocketCasts.knows(e) &&
      e.show != PocketCasts.filesShow;

  Json _short(Episode e) => Episode(
    id: e.id,
    show: e.show,
    title: e.title,
    url: e.url,
    published: e.published,
  ).toJson();

  void _tellLine(LineChange what, List<Episode> list) {
    if (!pocketCasts.isSignedIn) return;
    final theirs = [
      for (final e in list)
        if (_theirs(e)) _short(e),
    ];
    if (what == LineChange.all) {
      // Whatever was said before is in it.
      _lineChanges = [];
    } else if (theirs.isEmpty) {
      return;
    }
    _lineChanges.add({'do': what.name, 'at': _ms(), 'e': theirs});
    syncSoon();
  }

  /// Puts an episode in line: [where] is `now`, `next` or `last`. Next is right
  /// behind what plays, and the very top while nothing in line does.
  void queue(Episode e, String where) {
    _remember(e);
    if (where == 'now' && _upNext.firstOrNull == e.id) return;
    final rest = [
      for (final id in _upNext)
        if (id != e.id) id,
    ];
    final what =
        where == 'now' ||
            rest.isEmpty ||
            where == 'next' && rest.first != nowPlaying
        ? LineChange.first
        : where == 'next'
        ? LineChange.next
        : LineChange.last;
    _upNext = switch (what) {
      LineChange.first => [e.id, ...rest],
      LineChange.next => [rest.first, e.id, ...rest.skip(1)],
      _ => [...rest, e.id],
    };
    if (state(e.id).archived) _archive([e], false);
    _changed();
    _tellLine(what, [e]);
    unawaited(keepOffline());
  }

  void queueAll(List<Episode> list, String where) {
    for (final e in where == 'next' ? list.reversed : list) {
      queue(e, where);
    }
  }

  void unqueue(Episode e) {
    if (!_upNext.contains(e.id)) return;
    _upNext = [
      for (final id in _upNext)
        if (id != e.id) id,
    ];
    _changed();
    _tellLine(LineChange.remove, [e]);
  }

  /// Puts the whole line anew.
  void setLine(List<Episode> line) {
    line.forEach(_remember);
    _upNext = [for (final e in line) e.id];
    _changed();
    _tellLine(LineChange.all, line);
    unawaited(keepOffline());
  }

  /// Moves episodes to the top of the line, right behind what plays, or to its
  /// end. They stay in the order they have.
  void toEnd(List<Episode> some, {required bool top}) {
    final line = upNext, ids = {for (final e in some) e.id};
    final now = line.where((e) => e.id == nowPlaying);
    final rest = line.where((e) => e.id != nowPlaying);
    final moved = rest.where((e) => ids.contains(e.id));
    final others = rest.where((e) => !ids.contains(e.id));
    setLine([...now, if (top) ...moved, ...others, if (!top) ...moved]);
  }

  /// What plays after an episode: the next in line, or any of them.
  Episode? nextAfter(Episode e) {
    final line = [
      for (final n in upNext)
        if (n.id != e.id) n,
    ];
    if (line.isEmpty) return null;
    return settings.shuffles
        ? line[math.Random().nextInt(line.length)]
        : line.first;
  }

  /// Moves an episode within Up Next.
  void move(int from, int to) {
    final line = [...upNext];
    line.insert(to, line.removeAt(from));
    setLine(line);
  }

  // What was heard

  /// Notes for Pocket Casts that a part of an episode's state changed here.
  EpisodeState _marked(Episode e, EpisodeState s, List<String> parts) {
    if ((show(e.show)?.source ?? ShowSource.pocketcasts) !=
        ShowSource.pocketcasts) {
      return s;
    }
    final at = _ms();
    return s.copyWith(dirty: {...s.dirty, for (final p in parts) p: at});
  }

  void star(Episode e, bool on) => starAll([e], on);
  void starAll(List<Episode> list, bool on) {
    for (final e in list) {
      _remember(e);
      _setState(
        e.id,
        _marked(e, state(e.id).copyWith(starred: on), const ['star']),
      );
    }
    _changed();
    syncSoon();
  }

  void archive(List<Episode> list, bool on) {
    _archive(list, on);
    _changed();
    syncSoon();
  }

  void _archive(List<Episode> list, bool on) {
    for (final e in list) {
      if (state(e.id).archived == on) continue;
      _remember(e);
      _setState(
        e.id,
        _marked(
          e,
          state(e.id)
              .copyWith(archived: on, touchedAt: on ? null : DateTime.now()),
          const ['archive'],
        ),
      );
      if (on) {
        unqueue(e);
        unawaited(removeDownload(e));
      }
    }
  }

  void leaveOut(Episode e, Set<int> chapters) {
    _remember(e);
    _setState(
      e.id,
      _marked(e, state(e.id).copyWith(without: chapters), const ['chapters']),
    );
    _changed();
    syncSoon();
  }

  /// Keeps the place in an episode; [note] tells the others too, which is not
  /// needed for every tick of the clock.
  void savePlace(Episode e, double seconds, {bool note = false}) {
    _remember(e);
    final before = state(e.id);
    final started = before.seconds <= 0 || before.played;
    _setState(
      e.id,
      _marked(
        e,
        before.copyWith(
          seconds: seconds,
          played: false,
          heardAt: DateTime.now(),
        ),
        ['place', if (started) 'status'],
      ),
    );
    if (started) _turn++;
    if (!note) return;
    notifyListeners();
    unawaited(_tellPlace(e, seconds));
  }

  Future<void> _tellPlace(Episode e, double seconds, [bool? played]) async {
    final s = show(e.show);
    if (s?.source != ShowSource.server) return syncSoon(idle: played == null);
    final [_, account, item] = s!.id.split(':');
    final server = library.servers[account];
    if (server is! Audiobookshelf) return;
    try {
      await server.saveEpisode(item, e.id, seconds, e.duration, played);
    } on ServerException {
      // The next one gets through, or the one after.
    }
  }

  /// Notes that an episode was started, for the history.
  void started(Episode e) {
    if (!pocketCasts.isSignedIn || !_theirs(e)) return;
    _historyChanges.add({'do': 'add', 'episode': _short(e), 'at': _ms()});
    syncSoon();
  }

  void forget(Episode e) {
    _setState(e.id, state(e.id).unheard());
    if (pocketCasts.isSignedIn && _theirs(e)) {
      _historyChanges.add({'do': 'remove', 'episode': _short(e), 'at': _ms()});
    }
    _changed();
    syncSoon();
  }

  void forgetAll() {
    for (final e in _states.entries.toList()) {
      if (e.value.heardAt != null) _setState(e.key, e.value.unheard());
    }
    if (pocketCasts.isSignedIn) {
      _historyChanges = [
        {'do': 'clear', 'at': _ms()},
      ];
    }
    _changed();
    syncSoon();
  }

  void setPlayed(Episode e, bool played) => setAllPlayed([e], played);

  void setAllPlayed(List<Episode> list, bool played) {
    for (final e in list) {
      _remember(e);
      final before = state(e.id);
      _setState(
        e.id,
        _marked(
          e,
          before.copyWith(
            played: played,
            seconds: 0,
            heardAt: played ? before.heardAt ?? DateTime.now() : null,
          ),
          ['status', if (!played) 'place'],
        ),
      );
      if (played) {
        unqueue(e);
        final p = prefs(e.show);
        final rule = p.ownArchive ? p.afterPlayed : settings.afterPlayed;
        if (rule == AfterPlayed.atOnce &&
            (!before.starred || settings.archiveStarred)) {
          _archive([e], true);
        }
      } else if (before.archived) {
        _archive([e], false);
      }
      unawaited(_tellPlace(e, 0, played));
    }
    _changed();
    syncSoon();
  }

  /// Puts away what the rules say is over.
  void tidy() {
    final now = DateTime.now(), line = _upNext.toSet();
    final out = <Episode>[];
    for (final s in _shows) {
      final page = _pages[s.id];
      if (page == null) continue;
      final p = prefs(s.id);
      final rules = ArchiveRules(
        played: p.ownArchive ? p.afterPlayed : settings.afterPlayed,
        inactive: p.ownArchive ? p.inactive : settings.inactive,
        limit: p.limit,
        starredToo: settings.archiveStarred,
      );
      out.addAll(
        rules.outdated(
          page.episodes,
          state,
          (id) => id == nowPlaying || line.contains(id),
          now,
        ),
      );
    }
    if (out.isNotEmpty) archive(out, true);
  }

  // The account, see account.dart

  /// What uploaded files are shown under.
  static const filesShow = Show(
    id: PocketCasts.filesShow,
    source: ShowSource.pocketcasts,
    title: 'Files',
  );

  Future<void>? _syncing;
  Timer? _syncTimer;
  DateTime _syncedAt = DateTime(1970);

  /// Tells Pocket Casts a moment after the last change, so that a burst goes
  /// in one. [idle] changes, the place of what plays, wait for a minute.
  Future<void> syncSoon({bool now = false, bool idle = false}) async {
    if (!pocketCasts.isSignedIn || _since == 0) return;
    if (idle &&
        (_syncTimer != null ||
            DateTime.now().difference(_syncedAt).inSeconds < 60)) {
      return;
    }
    _syncTimer?.cancel();
    if (!now) {
      _syncTimer = Timer(const Duration(seconds: 4), () => syncSoon(now: true));
      return;
    }
    _syncTimer = null;
    try {
      await sync();
      if (problem == null) return;
      _answered();
    } on ServerException catch (e) {
      // Everything stays marked, and goes along the next time.
      _failed(e);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _again.rest();
    downloads.removeListener(_onDownloads);
    super.dispose();
  }
}
