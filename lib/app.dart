import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'data/covers.dart';
import 'data/downloads.dart';
import 'data/files.dart';
import 'data/library.dart';
import 'data/secrets.dart';
import 'data/settings.dart';
import 'data/storage.dart';
import 'device/device.dart';
import 'player/engine.dart';
import 'player/player.dart';
import 'podcasts/models.dart';
import 'podcasts/podcasts.dart';

export 'data/sections.dart';
export 'podcasts/podcasts.dart' show EpisodeSound, PocketAccount;

/// Everything the screens work with.
class Services {
  Services({
    required this.storage,
    required this.secrets,
    required this.files,
    required this.client,
    required AudioEngine engine,
    this.device = const Device(),
  }) {
    settings = Settings(storage);
    downloads = Downloads(storage, files);
    covers = Covers(client, files);
    library = Library(
      storage: storage,
      secrets: secrets,
      client: client,
      files: files,
      settings: settings,
      downloads: downloads,
    );
    podcasts = Podcasts(
      storage: storage,
      secrets: secrets,
      client: client,
      files: files,
      settings: settings,
      downloads: downloads,
      library: library,
    );
    player = Player(
      engine: engine,
      library: library,
      podcasts: podcasts,
      settings: settings,
      files: files,
      downloads: downloads,
    );
    podcasts.isMetered = device.isMetered;
    if (device.canNotify) podcasts.onNew = _tell;
  }

  final Storage storage;
  final SecretStore secrets;
  final LocalFiles files;
  final http.Client client;
  final Device device;
  late final Settings settings;
  late final Downloads downloads;
  late final Covers covers;
  late final Library library;
  late final Podcasts podcasts;
  late final Player player;

  Future<void> load() async {
    await settings.load();
    await downloads.load();
    await library.load();
    await podcasts.load();
  }

  Future<void>? _refreshing;

  /// Everything new from everywhere.
  Future<void> refresh() => _refreshing ??= () async {
    await library.sync();
    await podcasts.refresh();
  }().whenComplete(() => _refreshing = null);

  /// Goes on with what was on its way when the app was closed.
  Future<void> finishDownloads() async {
    // Streams left their files here once.
    for (final key in downloads.keys.toList()) {
      if (key.startsWith('stream:')) await downloads.remove(key);
    }
    await files.clear('streams');
    final wait = settings.wifiOnly && await device.isMetered();
    for (final key in downloads.interrupted) {
      final cut = key.indexOf(':');
      final kind = key.substring(0, cut), id = key.substring(cut + 1);
      if (kind == 'episode') {
        final e = podcasts.episode(id);
        if (e == null) {
          downloads.forget(key);
        } else if (!wait || await podcasts.isFetched(e)) {
          unawaited(podcasts.download(e));
        }
      } else if (library.book(id) case final b?) {
        unawaited(
          kind == 'text' ? library.fetchText(b) : library.fetchAudio(b),
        );
      } else {
        downloads.forget(key);
      }
    }
  }

  void _tell(List<(Show, Episode)> fresh) {
    // Whoever has Cadence open sees them come.
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return;
    }
    final shows = <String, List<(Show, Episode)>>{};
    for (final x in fresh) {
      (shows[x.$1.id] ??= []).add(x);
    }
    unawaited(
      device.notify([
        for (final MapEntry(key: id, value: list) in shows.entries)
          list.length == 1
              ? Notice(
                  id: list.first.$2.id,
                  title: list.first.$1.title,
                  text: list.first.$2.title,
                  open: 'episode:${list.first.$2.id}',
                )
              : Notice(
                  id: id,
                  title: '${list.first.$1.title}: ${list.length} new episodes',
                  text: [for (final (_, e) in list) e.title].join('\n'),
                  open: 'show:$id',
                ),
      ]),
    );
  }

  Future<void> flush() async {
    await player.flush();
    await library.flush();
    await podcasts.flush();
    await downloads.flush();
  }
}

class App extends InheritedWidget {
  const App({super.key, required this.services, required super.child});
  final Services services;

  static Services of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<App>()!.services;

  @override
  bool updateShouldNotify(App old) => false;
}
