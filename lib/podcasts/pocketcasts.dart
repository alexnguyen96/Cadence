import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../servers/api.dart';
import 'choices.dart';
import 'feed.dart';
import 'models.dart';
import 'proto.dart';

/// A sign-in on another device: the user types [code] at [address].
class Pairing {
  const Pairing(
    this.code,
    this.address,
    this.whole,
    this._secret,
    this.expires,
    this.wait,
  );
  final String code;
  final String address;

  /// The address with the code in it already.
  final String whole;
  final String _secret;
  final DateTime expires;
  final Duration wait;
}

/// What an account may do.
class Membership {
  const Membership({this.paid = false, this.tier = ''});
  final bool paid;
  final String tier;
  String get label => paid ? (tier.isEmpty ? 'Plus' : tier) : 'Free';
}

/// A show as the account follows it.
class Followed {
  const Followed(this.show, this.prefs, this.latest);
  final Show show;

  /// Only what the server said.
  final Map<Pref, Object> prefs;

  /// Its newest episode, to see whether the show needs a look.
  final String latest;
}

/// A change to an episode, or how the server has it. Null is no news.
class EpisodeNews {
  const EpisodeNews(
    this.id, {
    this.show = '',
    this.seconds,
    this.status,
    this.starred,
    this.archived,
    this.duration,
    this.without,
  });
  final String id;
  final String show;
  final int? seconds;

  /// 1 unplayed, 2 in progress, 3 played.
  final int? status;
  final bool? starred;
  final bool? archived;
  final int? duration;
  final Set<int>? without;
}

/// What changed in the account since it was last asked.
class News {
  News(this.at);

  /// The server's clock, to ask from next time.
  final int at;
  final shows = <(String, bool, Map<Pref, Object>)>[];
  final episodes = <EpisodeNews>[];
  final folders = <Folder>[];
}

/// A line of Up Next, before its show is known.
class Named {
  const Named(this.id, this.show, this.title, this.url, this.published);
  final String id;
  final String show;
  final String title;
  final String url;
  final int published;

  Episode get episode => Episode(
    id: id,
    show: show,
    title: title,
    url: url,
    published: DateTime.fromMillisecondsSinceEpoch(published),
  );
}

/// One change to Up Next, with its number at Pocket Casts.
enum LineChange { first, next, last, remove, all }

class PocketFile {
  const PocketFile(this.episode, this.seconds, this.status, this.image);
  final Episode episode;
  final int seconds;
  final int status;
  final String image;
}

/// Pocket Casts, spoken to as its iPhone app does it, see NOTICE.md. Cadence
/// names itself honestly in every request.
class PocketCasts {
  PocketCasts(
    this.client,
    Session? session, {
    this.onSession,
    this.device = '',
  }) {
    api = Api(
      _home,
      client,
      name: _name,
      // Every change goes along with its time, so once or twice is the same.
      repeats: true,
      session: session,
      onSession: onSession,
      renew: (old) async {
        final j = await api.send(
          'POST',
          '/user/token',
          body: {
            'grant_type': 'refresh_token',
            'refresh_token': old.refresh,
            'scope': _scope,
          },
          signed: false,
        );
        return _session(j as Json, old.refresh);
      },
    );
  }

  final http.Client client;
  final Future<void> Function(Session)? onSession;

  /// This installation.
  final String device;
  late final Api api;

  static const _name = 'Pocket Casts';
  static const _home = 'https://api.pocketcasts.com';
  static const _cache = 'https://podcast-api.pocketcasts.com';
  static const _lists = 'https://lists.pocketcasts.com';
  static const _static = 'https://static.pocketcasts.com/discover';
  static const _scope = 'mobile';

  /// The show that uploaded files are filed under.
  static const filesShow = 'da7aba5e-f11e-f11e-f11e-da7aba5ef11e';

  /// The folder of shows that are in none.
  static const noFolder = '973df93c-e4dc-41fb-879e-0c7b532ebb70';

  bool get isSignedIn => api.session != null;

  /// Its largest copy of a show's picture, and still a much squeezed one. See
  /// [Podcasts.sharpen].
  static String art(String show) =>
      'https://static.pocketcasts.com/discover/images/webp/960/$show.webp';

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  /// Up Next keeps whatever it is sent, and an entry without a proper id breaks
  /// reading it back.
  static bool knows(Episode e) =>
      _uuid.hasMatch(e.id) && _uuid.hasMatch(e.show) && e.url.isNotEmpty;

  // Signing in

  static Session _session(Json j, [String? refresh]) => Session(
    access: (j['accessToken'] ?? j['token']) as String,
    refresh: j['refreshToken'] as String? ?? refresh,
    expires: j['expiresIn'] is int
        ? DateTime.now().add(Duration(seconds: j['expiresIn'] as int))
        : null,
  );

  static Future<PbIn> _open(http.Client client, String path, Pb body) async =>
      PbIn(
        await Api(
              _home,
              client,
              name: _name,
            ).binary('POST', path, body: body.bytes, signed: false) ??
            Uint8List(0),
      );

  static Future<Session> signIn(
    http.Client client,
    String email,
    String password,
  ) async {
    final j = await Api(_home, client, name: _name).send(
      'POST',
      '/user/login_pocket_casts',
      body: {'email': email.trim(), 'password': password, 'scope': _scope},
      signed: false,
    );
    return _session(j as Json);
  }

  static Future<Session> register(
    http.Client client,
    String email,
    String password,
  ) async {
    final r = await _open(
      client,
      '/user/register',
      Pb()
        ..text(1, email.trim())
        ..text(2, password)
        ..text(3, _scope),
    );
    if (r.has(1) && !r.flag(1)) {
      throw const ServerException('There is an account with that address.');
    }
    return signIn(client, email, password);
  }

  static Future<void> forgot(http.Client client, String email) =>
      _open(client, '/user/forgot_password', Pb()..text(1, email.trim()));

  /// Starts a sign-in that ends in a browser, where Google and Apple accounts
  /// work too.
  static Future<Pairing> pair(http.Client client) async {
    final r = await _open(client, '/device/authorize', Pb()..text(1, _scope));
    final secret = r.text(1), address = r.text(3);
    if (secret.isEmpty) {
      throw const ServerException('Pocket Casts gave no code.');
    }
    return Pairing(
      r.text(2),
      address.isEmpty ? 'https://pocketcasts.com/pair' : address,
      r.text(4),
      secret,
      DateTime.now().add(Duration(seconds: r.number(5))),
      Duration(seconds: r.number(6) < 1 ? 5 : r.number(6)),
    );
  }

  /// The session once the user is done there, null until then.
  static Future<(Session, String)?> paired(
    http.Client client,
    Pairing p,
  ) async {
    final PbIn r;
    try {
      r = await _open(
        client,
        '/user/token',
        Pb()
          ..text(2, 'urn:ietf:params:oauth:grant-type:device_code')
          ..text(4, _scope)
          ..text(5, p._secret),
      );
    } on ServerException catch (e) {
      if (e.status == 400 || e.status == 401 || e.status == 428) return null;
      rethrow;
    }
    if (r.text(4).isEmpty) return null;
    return (
      Session(
        access: r.text(4),
        refresh: r.text(7).isEmpty ? null : r.text(7),
        expires: r.number(6) > 0
            ? DateTime.now().add(Duration(seconds: r.number(6)))
            : null,
      ),
      r.text(1),
    );
  }

  // The account

  Future<PbIn?> _ask(String path, Pb body) async {
    final b = await api.binary('POST', path, body: body.bytes);
    return b == null ? null : PbIn(b);
  }

  Future<PbIn> _get(String path) async =>
      PbIn(await api.binary('GET', path) ?? Uint8List(0));

  Future<Membership> membership() async {
    final r = await _get('/subscription/status');
    return Membership(paid: r.number(1) > 0, tier: r.text(14));
  }

  Future<int> lastSyncAt() async {
    final r = await _ask('/user/last_sync_at', Pb());
    if (r == null) return 0;
    if (r.number(2) > 0) return r.number(2);
    return DateTime.tryParse(r.text(1))?.millisecondsSinceEpoch ?? 0;
  }

  Future<(List<Followed>, List<Folder>)> shows() async {
    final r = await _ask('/user/podcast/list', Pb()..text(2, _scope));
    return (
      [
        for (final p in r?.messages(1) ?? const <PbIn>[])
          if (p.text(1).isNotEmpty)
            Followed(
              Show(
                id: p.text(1),
                source: ShowSource.pocketcasts,
                title: p.text(4),
                author: p.text(5),
                about: p.text(6),
                art: art(p.text(1)),
                link: p.text(7),
              ),
              {
                ..._settings(p.message(17)),
                if (p.has(3)) Pref.first: p.number(3),
                if (p.has(13)) Pref.last: p.number(13),
                Pref.folder: _folder(p.maybeText(14)),
                Pref.position: ?p.maybeNumber(15),
                Pref.added: ?p.time(16),
              },
              p.text(10),
            ),
      ],
      [
        for (final f in r?.messages(2) ?? const <PbIn>[])
          Folder(
            id: f.text(1),
            name: f.text(2),
            color: f.number(3),
            position: f.number(4),
            order: pick(ShowOrder.values, f.number(5), ShowOrder.added),
            added: f.time(6) ?? 0,
          ),
      ],
    );
  }

  static String _folder(String? id) => id == null || id == noFolder ? '' : id;

  static Map<Pref, Object> _settings(PbIn? m) => {
    if (m != null)
      for (final p in Pref.values)
        if (p.field > 0)
          if (m.message(p.field) case final s? when s.has(1))
            p: switch (p.usual) {
              bool() => s.maybeFlag(1) ?? false,
              double() => s.maybeDecimal(1) ?? 0.0,
              _ => s.maybeNumber(1) ?? 0,
            },
  };

  /// Where the account is in every episode of a show.
  Future<List<EpisodeNews>> states(String show) async {
    final r = await _ask(
      '/user/podcast/episodes',
      Pb()
        ..text(2, _scope)
        ..text(3, show),
    );
    return [
      for (final e in r?.messages(1) ?? const <PbIn>[])
        EpisodeNews(
          e.text(1),
          show: show,
          status: e.number(2),
          seconds: e.number(3),
          archived: e.flag(4),
          starred: e.flag(5),
          duration: e.number(6),
          without: _numbers(e.text(8)),
        ),
    ];
  }

  static Set<int> _numbers(String list) => {
    for (final n in list.split(',')) ?int.tryParse(n),
  };

  // Changes, both ways

  /// Tells the server what [records] say and hears what is new since [since].
  Future<News> sync(int since, List<Pb> records, {String country = ''}) async {
    final body = Pb()
      ..number(1, DateTime.now().millisecondsSinceEpoch)
      ..number(2, since)
      ..text(3, country)
      ..text(4, device);
    for (final r in records) {
      body.message(5, r);
    }
    body.value(6, 1);
    final r = await _ask('/user/sync/update', body);
    final news = News(r?.number(1) ?? since);
    for (final record in r?.messages(2) ?? const <PbIn>[]) {
      if (record.message(1) case final p?) {
        news.shows.add((
          p.text(1),
          p.maybeFlag(3) ?? !(p.maybeFlag(2) ?? false),
          {
            ..._settings(p.message(10)),
            Pref.first: ?p.maybeNumber(4),
            Pref.last: ?p.maybeNumber(6),
            if (p.has(7)) Pref.folder: _folder(p.maybeText(7)),
            Pref.position: ?p.maybeNumber(8),
            Pref.added: ?p.time(9),
          },
        ));
      } else if (record.message(2) case final e?) {
        news.episodes.add(
          EpisodeNews(
            e.text(1),
            show: e.text(2),
            archived: e.maybeFlag(3),
            duration: e.maybeNumber(5),
            status: e.maybeNumber(7),
            seconds: e.maybeNumber(9),
            starred: e.maybeFlag(11),
            without: e.has(14) ? _numbers(e.text(13)) : null,
          ),
        );
      } else if (record.message(5) case final f?) {
        news.folders.add(
          Folder(
            id: f.text(1),
            name: f.text(3),
            color: f.number(4),
            position: f.number(5),
            order: pick(ShowOrder.values, f.number(6), ShowOrder.added),
            added: f.time(7) ?? 0,
            gone: f.flag(2),
          ),
        );
      }
      // Playlists and bookmarks stay as they are on the account.
    }
    return news;
  }

  static Pb showRecord(String id, ShowPrefs p, {required bool follows}) {
    final m = Pb()
      ..text(1, id)
      ..value(2, !follows)
      ..value(3, follows)
      ..value(4, p.first)
      ..value(6, p.last)
      ..value(7, p.folder.isEmpty ? noFolder : p.folder)
      ..value(8, p.position)
      ..time(9, p.added > 0 ? p.added : null);
    final changed = Pb();
    var any = false;
    for (final e in p.dirty.entries) {
      if (e.key.field == 0) continue;
      any = true;
      changed.message(
        e.key.field,
        Pb()
          ..value(1, p[e.key])
          ..time(3, e.value),
      );
    }
    if (any) m.message(10, changed);
    return Pb()..message(1, m);
  }

  static Pb episodeRecord(String id, String show, EpisodeState s, int length) {
    final m = Pb()
      ..text(1, id)
      ..text(2, show);
    s.dirty.forEach((what, at) {
      switch (what) {
        case 'archive':
          m
            ..value(3, s.archived)
            ..value(4, at);
        case 'status':
          m
            ..value(
              7,
              s.played
                  ? 3
                  : s.seconds > 0
                  ? 2
                  : 1,
            )
            ..value(8, at);
        case 'place':
          m
            ..value(9, s.seconds.round())
            ..value(10, at);
          if (length > 0) {
            m
              ..value(5, length)
              ..value(6, at);
          }
        case 'star':
          m
            ..value(11, s.starred)
            ..value(12, at);
        case 'chapters':
          m
            ..text(13, (s.without.toList()..sort()).join(','))
            ..value(14, at);
      }
    });
    return Pb()..message(2, m);
  }

  static Pb folderRecord(Folder f) => Pb()
    ..message(
      5,
      Pb()
        ..text(1, f.id)
        ..flag(2, f.gone)
        ..text(3, f.name)
        ..number(4, f.color)
        ..number(5, f.position)
        ..number(6, f.order.index)
        ..time(7, f.added),
    );

  /// Tells of changes to Up Next and returns it whole with its new stamp, or
  /// null when it is as it was.
  Future<(int, List<Named>)?> upNext(
    int stamp,
    List<(LineChange, int, List<Episode>)> changes,
  ) async {
    final m = Pb()..number(1, stamp);
    for (final (what, at, episodes) in changes) {
      final c = Pb();
      if (what == LineChange.all) {
        c
          ..number(2, 5)
          ..number(3, at);
        for (final e in episodes) {
          c.message(
            7,
            Pb()
              ..text(1, e.id)
              ..text(4, e.title)
              ..text(5, e.url)
              ..text(6, e.show)
              ..time(7, e.published.millisecondsSinceEpoch),
          );
        }
      } else {
        final e = episodes.first;
        c
          ..text(1, e.id)
          ..number(2, what.index + 1)
          ..number(3, at)
          ..text(4, e.title)
          ..text(5, e.url)
          ..text(6, e.show)
          ..time(8, e.published.millisecondsSinceEpoch);
      }
      m.message(2, c);
    }
    final r = await _ask(
      '/up_next/sync',
      Pb()
        ..number(1, DateTime.now().millisecondsSinceEpoch)
        ..text(2, '2')
        ..message(4, m)
        ..text(6, device),
    );
    if (r == null) return null;
    return (
      r.number(1),
      [
        for (final e in r.messages(4))
          if (e.text(4).isNotEmpty)
            Named(e.text(4), e.text(3), e.text(1), e.text(2), e.time(5) ?? 0),
      ],
    );
  }

  /// What was listened to. Each change names an episode and when, or takes it
  /// out again; `clear` forgets all.
  Future<(int, int, List<(Named, int, bool)>)?> history(
    int stamp,
    List<Json> changes,
  ) async {
    final body = Pb()
      ..number(1, DateTime.now().millisecondsSinceEpoch)
      ..number(2, stamp);
    for (final c in changes) {
      final e = c['episode'] == null
          ? null
          : Episode.fromJson(c['episode'] as Json);
      body.message(
        3,
        Pb()
          ..number(1, switch (c['do']) {
            'add' => 1,
            'remove' => 2,
            _ => 3,
          })
          ..text(2, e?.show ?? '')
          ..text(3, e?.id ?? '')
          ..number(4, c['at'] as int)
          ..text(5, e?.title ?? '')
          ..text(6, e?.url ?? '')
          ..time(7, e?.published.millisecondsSinceEpoch),
      );
    }
    body.text(4, '1');
    final r = await _ask('/history/sync', body);
    if (r == null) return null;
    return (
      r.number(1),
      r.number(2),
      [
        for (final c in r.messages(3))
          (
            Named(c.text(3), c.text(2), c.text(5), c.text(6), c.time(7) ?? 0),
            c.number(4),
            c.number(1) == 1,
          ),
      ],
    );
  }

  /// Sends the settings that changed here, and returns those that changed
  /// elsewhere: how far the buttons skip, and the order of the shows.
  Future<({int? back, int? forward, int? order})> settings({
    int? back,
    int? forward,
    int? order,
  }) async {
    final r = await _ask(
      '/user/named_settings/update',
      Pb()
        ..text(2, 'Cadence')
        ..message(
          3,
          Pb()
            ..value(2, order)
            ..value(5, forward)
            ..value(6, back),
        ),
    );
    int? changed(int field) {
      final s = r?.message(field);
      return s != null && (s.maybeFlag(2) ?? false) ? s.maybeNumber(1) : null;
    }

    return (back: changed(6), forward: changed(5), order: changed(2));
  }

  // Uploaded files, for subscribers

  Future<(List<PocketFile>, int used, int total)> files() async {
    final PbIn r;
    try {
      r = await _get('/files');
    } on ServerException catch (e) {
      if (e.status != 401 && e.status != 403) rethrow;
      throw const ServerException('Files need Pocket Casts Plus.', status: 402);
    }
    final usage = r.message(2);
    return (
      [
        for (final f in r.messages(1))
          PocketFile(
            Episode(
              id: f.text(1),
              show: filesShow,
              title: f.text(2),
              url: 'file',
              published: DateTime.fromMillisecondsSinceEpoch(f.time(10) ?? 0),
              size: f.number(3),
              mime: f.text(4),
              duration: f.number(9).toDouble(),
              art: f.text(12).isEmpty ? null : f.text(12),
            ),
            f.number(5),
            f.number(7),
            f.text(12),
          ),
      ],
      usage?.number(2) ?? 0,
      usage?.number(1) ?? 0,
    );
  }

  /// Where a file plays from, for a while.
  Future<String> fileUrl(String id) async =>
      (await api.get('/files/play/$id') as Json)['url'] as String;

  Future<void> saveFile(String id, double seconds, int status) => _ask(
    '/files',
    Pb()..message(
      1,
      Pb()
        ..text(1, id)
        ..value(3, seconds.round())
        ..value(4, status),
    ),
  );

  Future<void> renameFile(String id, String title) => _ask(
    '/files',
    Pb()..message(
      1,
      Pb()
        ..text(1, id)
        ..text(2, title),
    ),
  );

  Future<void> deleteFile(String id) =>
      api.binary('DELETE', '/files/$id', body: (Pb()..text(1, id)).bytes);

  /// Puts a file into the account and returns its id.
  Future<void> upload({
    required String id,
    required String title,
    required String mime,
    required int size,
    required int seconds,
    required Stream<List<int>> bytes,
    void Function(double)? onProgress,
  }) async {
    final r = await _ask(
      '/files/upload/request',
      Pb()
        ..text(1, id)
        ..text(2, title)
        ..number(3, size)
        ..text(4, mime)
        ..number(5, seconds)
        ..value(6, 1),
    );
    final url = r?.text(2) ?? '';
    if (url.isEmpty) {
      throw const ServerException('Pocket Casts does not take the file.');
    }
    final request = http.StreamedRequest('PUT', Uri.parse(url))
      ..contentLength = size
      ..headers['Content-Type'] = mime;
    final answer = client.send(request);
    var sent = 0;
    await for (final part in bytes) {
      request.sink.add(part);
      sent += part.length;
      onProgress?.call(size > 0 ? sent / size : 0);
    }
    await request.sink.close();
    final status = (await answer).statusCode;
    if (status ~/ 100 != 2) {
      throw ServerException(
        'The upload was refused ($status).',
        status: status,
      );
    }
  }

  // Ratings

  /// The average of everyone's stars, and how many gave some.
  Future<(double, int)> rating(String show) async {
    final j = await _json('$_cache/podcast/rating/$show') as Json;
    return (_number(j['average']), _number(j['total']).round());
  }

  Future<int> myRating(String show) async {
    final r = await _ask('/user/podcast_rating/show', Pb()..text(1, show));
    return r?.number(4) ?? 0;
  }

  Future<void> rate(String show, int stars) => _ask(
    '/user/podcast_rating/add',
    Pb()
      ..text(1, show)
      ..number(2, stars),
  );

  // Open to everyone

  Future<dynamic> _json(String url) async => (await _page(url, null)).$1;

  /// The document at [url] and its tag, or null when [etag] still stands.
  Future<(dynamic, String?)> _page(String url, String? etag) async {
    final http.Response r;
    try {
      r = await insist(
        () => client
            .get(
              Uri.parse(url),
              headers: {...agentHeader, 'If-None-Match': ?etag},
            )
            .timeout(const Duration(seconds: 30)),
        times: 1,
      );
    } on Exception {
      throw const ServerException('Pocket Casts cannot be reached.');
    }
    if (r.statusCode == 304) return (null, etag);
    if (r.statusCode != 200) {
      throw ServerException(
        'Pocket Casts answered ${r.statusCode}.',
        status: r.statusCode,
      );
    }
    return (_decode(r.bodyBytes), r.headers['etag']);
  }

  static dynamic _decode(List<int> bytes) {
    // Some are packed without saying so.
    if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      bytes = const GZipDecoder().decodeBytes(bytes);
    }
    return jsonDecode(utf8.decode(bytes, allowMalformed: true));
  }

  static Show show(Json p) => Show(
    id: p['uuid'] as String,
    source: ShowSource.pocketcasts,
    title: p['title'] as String? ?? '',
    author: p['author'] as String? ?? '',
    about: p['description'] as String? ?? '',
    art: art(p['uuid'] as String),
    feed: p['feed'] as String?,
    link: p['url'] as String? ?? p['website'] as String? ?? '',
    category: (p['category'] as String? ?? '').split('\n').first,
    support: switch (p['fundings']) {
      [final Map<dynamic, dynamic> f, ...] => f['url'] as String? ?? '',
      _ => '',
    },
  );

  /// The show at a feed's address, which only an account may ask for.
  Future<Show?> byFeed(String url) async {
    final j = await api.post('/discover/search', {'term': url}) as Json;
    final found = (j['podcasts'] as List? ?? const []).cast<Json>();
    return found.isEmpty ? null : show(found.first);
  }

  /// Finds shows and episodes by words. An episode comes with its show.
  Future<(List<Show>, List<(Episode, Show)>)> search(String term) async {
    final http.Response r;
    try {
      r = await insist(
        () => client
            .post(
              Uri.parse('https://cache.pocketcasts.com/v2/search/combined'),
              headers: {...agentHeader, 'Content-Type': 'application/json'},
              body: jsonEncode({'term': term}),
            )
            .timeout(const Duration(seconds: 20)),
        times: 1,
      );
    } on Exception {
      throw const ServerException('Pocket Casts cannot be reached.');
    }
    if (r.statusCode != 200) {
      throw ServerException(
        'Pocket Casts answered ${r.statusCode}.',
        status: r.statusCode,
      );
    }
    final found = ((_decode(r.bodyBytes) as Json)['results'] as List)
        .cast<Json>();
    return (
      [
        for (final p in found)
          if (p['type'] == 'podcast') show(p),
      ],
      [
        for (final e in found)
          if (e['type'] == 'episode')
            (
              _episode(e, e['podcast_uuid'] as String),
              Show(
                id: e['podcast_uuid'] as String,
                source: ShowSource.pocketcasts,
                title: e['podcast_title'] as String? ?? '',
                art: art(e['podcast_uuid'] as String),
              ),
            ),
      ],
    );
  }

  static Episode _episode(Json e, String show) => Episode(
    id: e['uuid'] as String,
    show: show,
    title: e['title'] as String? ?? '',
    url: e['url'] as String? ?? '',
    published:
        parseDate((e['published'] ?? e['published_date'] ?? '') as String) ??
        DateTime(1970),
    duration: _number(e['duration']),
    size: _number(e['file_size']).toInt(),
    mime: e['file_type'] as String? ?? '',
    season: _number(e['season']).toInt(),
    number: _number(e['number']).toInt(),
    trailer: e['type'] == 'trailer',
  );

  /// A show with its episodes and the page's tag, or null when it is still as
  /// it was with [etag].
  Future<(Show, List<Episode>, String?)?> full(
    String id, {
    String? etag,
  }) async {
    final (page, tag) = await _page('$_cache/podcast/full/$id', etag);
    if (page == null) return null;
    final j = (page as Json)['podcast'] as Json;
    final episodes = [
      for (final e in (j['episodes'] as List? ?? const []).cast<Json>())
        _episode(e, id),
    ]..sort((a, b) => b.published.compareTo(a.published));
    return (show({...j, 'uuid': id}), episodes, tag);
  }

  /// The show notes of a show's episodes, by episode.
  Future<Map<String, Episode Function(Episode)>> notes(String show) async {
    final j = await _json('$_cache/mobile/show_notes/full/$show') as Json;
    return {
      for (final n in ((j['podcast'] as Json)['episodes'] as List).cast<Json>())
        n['uuid'] as String: (e) => e.copyWith(
          notes: n['show_notes'] as String?,
          art: n['image'] as String?,
          link: n['link'] as String?,
          chapters: n['chapters_url'] as String?,
          transcripts: [
            for (final t in [
              ...?(n['transcripts'] as List?),
              ...?(n['pocket_casts_transcripts'] as List?),
            ].cast<Json>())
              TranscriptLink(t['url'] as String, t['type'] as String? ?? ''),
          ],
        ),
    };
  }

  /// What the discover page shows, with the regions it comes in.
  Future<Json> layout() async =>
      await _json('$_static/ios/content_v2.json') as Json;

  /// The list at an address of the discover page.
  Future<Json> listAt(String url) async {
    final j = await _json(url);
    return j is Json ? j : {'items': j};
  }

  Future<Json> list(String id) => listAt('$_lists/$id.json');

  /// The page of an episode, for sharing it.
  static String link(Episode e, [double? at]) =>
      'https://pca.st/episode/${e.id}'
      '${at != null && at >= 1 ? '?t=${at.round()}' : ''}';
  static String linkTo(Show s) => 'https://pca.st/podcast/${s.id}';
}

double _number(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
