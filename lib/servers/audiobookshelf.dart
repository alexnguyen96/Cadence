import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/text.dart';
import 'api.dart';
import 'desk.dart';
import 'server.dart';

/// An Audiobookshelf server. https://api.audiobookshelf.org
class Audiobookshelf extends BookServer {
  Audiobookshelf(
    super.account,
    http.Client client,
    Session session, {
    Future<void> Function(Session)? onSession,
    required this.device,
  }) {
    api = Api(
      account.url,
      client,
      session: session,
      onSession: onSession,
      renew: (old) async {
        final j = await api.send(
          'POST',
          '/auth/refresh',
          extra: {'x-refresh-token': old.refresh!},
          signed: false,
        );
        return _session((j as Json)['user'] as Json);
      },
    );
  }

  @override
  late final Api api;
  @override
  late final Desk desk = AbsDesk(this);
  @override
  bool get keepsOpinions => false;

  /// This installation, so that the server can tell its sessions apart.
  final String device;

  /// Signs in with a name and password. An empty [user] means that [password]
  /// is an API key.
  static Future<(String user, Session)> signIn(
    http.Client client,
    String url,
    String user,
    String password,
  ) async {
    if (user.isEmpty) {
      final session = Session(access: password);
      final j = await Api(url, client, session: session).get('/api/me') as Json;
      return (j['username'] as String? ?? '', session);
    }
    try {
      final j = await Api(url, client).send(
        'POST',
        '/login',
        body: {'username': user, 'password': password},
        extra: {'x-return-tokens': 'true'},
        signed: false,
      ) as Json;
      final u = j['user'] as Json;
      return (u['username'] as String? ?? user, _session(u));
    } on ServerException catch (e) {
      if (!e.isSignedOut) rethrow;
      throw const ServerException(
        'That name and password are not right.',
        status: 401,
      );
    }
  }

  static Session _session(Json user) {
    final access = user['accessToken'] as String?;
    // Servers before 2.26 give one token that does not run out.
    if (access == null) return Session(access: user['token'] as String);
    return Session(
      access: access,
      refresh: user['refreshToken'] as String?,
      expires: jwtExpiry(access),
    );
  }

  @override
  Future<List<ServerLibrary>> libraries() async {
    final j = await api.get('/api/libraries') as Json;
    return [
      for (final l in (j['libraries'] as List).cast<Json>())
        ServerLibrary(
          l['id'] as String,
          l['name'] as String,
          podcasts: l['mediaType'] == 'podcast',
        ),
    ];
  }

  @override
  Future<Catalog> books({void Function(Catalog)? onSome}) async {
    final me = await api.get('/api/me') as Json;
    final places = <String, Place>{};
    final opinions = <String, Opinion>{};
    for (final p in (me['mediaProgress'] as List? ?? const []).cast<Json>()) {
      if (p['episodeId'] != null) continue;
      final id = '${account.id}:${p['libraryItemId']}';
      places[id] = _place(p);
      opinions[id] = Opinion(
        status: p['isFinished'] == true
            ? ReadStatus.read
            : p['hideFromContinueListening'] == true
            ? ReadStatus.onHold
            : null,
        begun: switch (p['startedAt']) {
          final int at => DateTime.fromMillisecondsSinceEpoch(at),
          _ => null,
        },
        updated: places[id]!.updated,
      );
    }
    final all = <Book>[];
    for (final library in await libraries()) {
      if (library.podcasts || account.hidden.contains(library.id)) continue;
      const size = 500;
      for (var page = 0; ; page++) {
        final j = await api.get('/api/libraries/${library.id}/items', {
          'limit': size,
          'page': page,
          'minified': 1,
        }) as Json;
        final items = (j['results'] as List).cast<Json>();
        all.addAll(items.map(_book));
        onSome?.call(Catalog(List.of(all), places, opinions));
        if (items.length < size) break;
      }
    }
    return Catalog(all, places, opinions);
  }

  Book _book(Json item) {
    final media = item['media'] as Json;
    final m = media['metadata'] as Json;
    final tracks = media['numTracks'] as int? ?? 0;
    final series = _series(m['seriesName'] as String? ?? '');
    return Book(
      account: account.id,
      remote: item['id'] as String,
      library: item['libraryId'] as String? ?? '',
      title: m['title'] as String? ?? 'Untitled',
      subtitle: m['subtitle'] as String? ?? '',
      author: m['authorName'] as String? ?? '',
      narrator: m['narratorName'] as String? ?? '',
      series: series.$1,
      seriesIndex: series.$2,
      description: m['description'] as String? ?? '',
      genres: (m['genres'] as List? ?? const []).cast<String>(),
      tags: (media['tags'] as List? ?? const []).cast<String>(),
      publisher: m['publisher'] as String? ?? '',
      year: int.tryParse('${m['publishedYear'] ?? ''}') ?? 0,
      language: m['language'] as String? ?? '',
      format: media['ebookFormat'] as String?,
      audio: tracks > 0,
      duration: (media['duration'] as num?)?.toDouble() ?? 0,
      size: (media['size'] as num?)?.toInt() ?? 0,
      cover: media['coverPath'] == null ? null : '${item['updatedAt'] ?? 0}',
      added: DateTime.fromMillisecondsSinceEpoch(item['addedAt'] as int? ?? 0),
    );
  }

  /// `Discworld #3, Other #1` is the first series and its number.
  static (String, String) _series(String s) {
    final first = s.split(RegExp(r', (?=[^,]*#|[^,]*$)')).first;
    final m = RegExp(r'^(.*?) #([^#]+)$').firstMatch(first);
    return m == null ? (first, '') : (m[1]!, m[2]!);
  }

  static Place _place(Json p) {
    final finished = p['isFinished'] as bool? ?? false;
    return Place(
      seconds: (p['currentTime'] as num?)?.toDouble() ?? 0,
      heard: finished ? 1 : (p['progress'] as num?)?.toDouble() ?? 0,
      read: (p['ebookProgress'] as num?)?.toDouble() ?? 0,
      cfi: _location(p['ebookLocation'], (s) => s.startsWith('epubcfi')),
      page: int.tryParse('${p['ebookLocation'] ?? ''}'),
      finished: finished,
      finishedAt: switch (p['finishedAt']) {
        final int at => DateTime.fromMillisecondsSinceEpoch(at),
        _ => null,
      },
      updated: DateTime.fromMillisecondsSinceEpoch(
        p['lastUpdate'] as int? ?? 0,
      ),
    );
  }

  static String? _location(Object? v, bool Function(String) ok) =>
      v is String && ok(v) ? v : null;

  @override
  Future<Listening> listen(Book book) => play(book.remote);

  /// Opens a playback session for a book, or an [episode] of a podcast.
  Future<Listening> play(String item, [String? episode]) async {
    final j = await api.post(
      '/api/items/$item/play${episode == null ? '' : '/$episode'}',
      {
        'deviceInfo': {
          'deviceId': device,
          'clientName': 'Cadence',
          'clientVersion': appVersion,
        },
        'mediaPlayer': 'Cadence',
        'forceDirectPlay': true,
        'supportedMimeTypes': const [
          'audio/mpeg', 'audio/mp4', 'audio/aac', 'audio/flac', //
          'audio/ogg', 'audio/opus', 'audio/x-m4b',
        ],
      },
    ) as Json;
    return _AbsSession(this, j);
  }

  /// A track's address. New servers give one that needs no token.
  String trackUrl(String content) {
    final url = content.startsWith('http') ? content : '${account.url}$content';
    return content.startsWith('/public/')
        ? url
        : '$url?token=${api.session!.access}';
  }

  @override
  Future<Place?> place(Book book) => placeOf(book.remote);

  Future<Place?> placeOf(String item, [String? episode]) async {
    try {
      final p = await api.get(
        '/api/me/progress/$item${episode == null ? '' : '/$episode'}',
      );
      return p is Json ? _place(p) : null;
    } on ServerException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  @override
  Future<void> savePlace(Book book, Place place) =>
      api.patch('/api/me/progress/${book.remote}', {
        if (book.audio && place.seconds > 0) ...{
          'duration': book.duration,
          'currentTime': place.seconds,
          'progress': place.heard,
        },
        if (place.read > 0) 'ebookProgress': place.read,
        if (place.cfi != null)
          'ebookLocation': place.cfi
        else if (place.page != null)
          'ebookLocation': '${place.page}',
        'lastUpdate': place.updated.millisecondsSinceEpoch,
      });

  Future<void> saveEpisode(
    String item,
    String episode,
    double seconds,
    double duration,
    bool? finished,
  ) => api.patch('/api/me/progress/$item/$episode', {
    'currentTime': seconds,
    if (duration > 0) ...{
      'duration': duration,
      'progress': (seconds / duration).clamp(0, 1),
    },
    'isFinished': ?finished,
  });

  @override
  Future<void> setStatus(Book book, ReadStatus status) async {
    // It has no list of books to read later, nor more than these two marks.
    if (status == ReadStatus.want) return;
    await api.patch('/api/me/progress/${book.remote}', {
      'isFinished': status == ReadStatus.read,
      'hideFromContinueListening': status.aside,
    });
  }

  // Ratings and notes stay on this device: this server has no place for them.
  @override
  Future<void> rate(Book book, double rating) async {}
  @override
  Future<void> saveNote(Book book, String note) async {}

  @override
  Future<void> forget(
    Book book, {
    required bool text,
    required bool audio,
  }) async {
    final path = '/api/me/progress/${book.remote}';
    if (text != book.readable || audio != book.audio) {
      await api.patch(path, {
        if (text) ...{'ebookProgress': 0, 'ebookLocation': ''},
        if (audio) ...{'currentTime': 0, 'progress': 0},
      });
      return;
    }
    try {
      final p = await api.get(path) as Json;
      await api.delete('/api/me/progress/${p['id']}');
    } on ServerException catch (e) {
      if (e.status != 404) rethrow; // there was nothing to forget
    }
  }

  @override
  CoverSource? cover(Book book, {bool large = false}) =>
      book.cover == null ? null : coverOf(book.remote, book.cover!, large);

  CoverSource coverOf(String item, String version, bool large) => CoverSource(
    'abs-$item-$version-${large ? 'l' : 's'}',
    '${account.url}/api/items/$item/cover?width=${large ? 1000 : 400}'
        '&format=jpeg&ts=$version',
    api.freshHeaders,
  );

  @override
  Future<(Uri, Map<String, String>)> readable(Book book) async =>
      (api.uri('/api/items/${book.remote}/ebook'), await api.freshHeaders());

  // Audiobookshelf keeps bookmarks in audio. It has none for text, and no
  // highlights.
  @override
  Future<List<Mark>> marks(Book book) async {
    final me = await api.get('/api/me') as Json;
    return [
      for (final b in (me['bookmarks'] as List? ?? const []).cast<Json>())
        if (b['libraryItemId'] == book.remote)
          Mark(
            id: '${book.id}@${b['time']}',
            book: book.id,
            seconds: (b['time'] as num).toDouble(),
            text: b['title'] as String? ?? '',
            created: DateTime.fromMillisecondsSinceEpoch(
              b['createdAt'] as int? ?? 0,
            ),
            remote: '${b['time']}',
          ),
    ];
  }

  @override
  Future<List<Mark>?> highlights() async => null;

  @override
  Future<String?> addMark(Book book, Mark mark) async {
    if (!mark.isAudio) return null;
    final time = mark.seconds!.floor();
    await api.post('/api/me/item/${book.remote}/bookmark', {
      'time': time,
      'title': mark.text.isEmpty ? clock(mark.seconds!) : mark.text,
    });
    return '$time';
  }

  @override
  Future<void> updateMark(Book book, Mark mark) async {
    if (mark.remote == null) return;
    await api.patch('/api/me/item/${book.remote}/bookmark', {
      'time': num.parse(mark.remote!),
      'title': mark.text,
    });
  }

  @override
  Future<void> removeMark(Book book, Mark mark) async {
    if (mark.remote == null) return;
    await api.delete('/api/me/item/${book.remote}/bookmark/${mark.remote}');
  }

  @override
  Future<List<Shelf>> shelves() async {
    final lists = await api.get('/api/playlists') as Json;
    return [
      for (final p in (lists['playlists'] as List).cast<Json>()) ?_playlist(p),
    ];
  }

  /// Null for a playlist of podcast episodes.
  Shelf? _playlist(Json p) {
    final items = (p['items'] as List? ?? const []).cast<Json>();
    if (items.any((i) => i['episodeId'] != null)) return null;
    return Shelf(
      id: '${account.id}:${p['id']}',
      name: p['name'] as String,
      account: account.id,
      kind: ShelfKind.playlist,
      books: [for (final i in items) '${account.id}:${i['libraryItemId']}'],
    );
  }

  // Podcasts

  Future<List<Json>> podcasts() async {
    final all = <Json>[];
    for (final library in await libraries()) {
      if (!library.podcasts || account.hidden.contains(library.id)) continue;
      final j = await api.get('/api/libraries/${library.id}/items', {
        'limit': 0,
        'minified': 1,
      }) as Json;
      all.addAll((j['results'] as List).cast<Json>());
    }
    return all;
  }

  Future<Json> item(String id) async =>
      await api.get('/api/items/$id', {'expanded': 1}) as Json;

  Future<Map<String, Place>> episodePlaces() async {
    final me = await api.get('/api/me') as Json;
    return {
      for (final p in (me['mediaProgress'] as List? ?? const []).cast<Json>())
        if (p['episodeId'] != null) p['episodeId'] as String: _place(p),
    };
  }
}

class _AbsSession implements Listening {
  _AbsSession(this.server, Json j)
    : id = j['id'] as String,
      place = Place(
        seconds: (j['currentTime'] as num?)?.toDouble() ?? 0,
        updated: DateTime.now(),
      ),
      recording = Recording(
        duration: (j['duration'] as num?)?.toDouble() ?? 0,
        tracks: [
          for (final t in (j['audioTracks'] as List).cast<Json>())
            Track(
              url: server.trackUrl(t['contentUrl'] as String),
              duration: (t['duration'] as num?)?.toDouble() ?? 0,
              start: (t['startOffset'] as num?)?.toDouble() ?? 0,
              id: '${t['index']}',
              mime: t['mimeType'] as String? ?? '',
            ),
        ],
        chapters: [
          for (final c in (j['chapters'] as List? ?? const []).cast<Json>())
            Chapter(
              c['title'] as String? ?? '',
              (c['start'] as num).toDouble(),
              (c['end'] as num).toDouble(),
            ),
        ],
      );

  final Audiobookshelf server;
  final String id;
  @override
  final Place place;
  @override
  final Recording recording;

  // Without the time spent listening, it keeps the place and no statistics.
  Json _body(double seconds) => {
    'currentTime': seconds,
    'timeListened': 0,
    'duration': recording.duration,
  };

  @override
  Future<void> report(double seconds) =>
      server.api.post('/api/session/$id/sync', _body(seconds));

  @override
  Future<void> end(double seconds) =>
      server.api.post('/api/session/$id/close', _body(seconds));
}
