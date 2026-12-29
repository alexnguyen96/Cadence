import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';

import '../data/files.dart';
import '../data/settings.dart';
import 'browse.dart';
import 'player.dart';

/// The lock screen, the control centre, headphones, watches and cars.
class SystemControls extends BaseAudioHandler with SeekHandler {
  SystemControls(this.player, this.files, this.artFile) {
    player.addListener(_show);
  }

  final Player player;
  final LocalFiles files;

  /// The cover as a file, which the system can read without a sign-in.
  final Future<Uri?> Function() artFile;

  late final _browser = Browser(player);

  static final _apple =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  String _shown = '';
  Uri? _art;

  static Future<SystemControls> start(
    Player player,
    LocalFiles files,
    Future<Uri?> Function() artFile,
  ) => AudioService.init(
    builder: () => SystemControls(player, files, artFile),
    config: AudioServiceConfig(
      androidNotificationChannelId: 'io.github.alexnguyen96.cadence.audio',
      androidNotificationChannelName: 'Playback',
      androidNotificationIcon: 'drawable/ic_notification',
      androidStopForegroundOnPause: true,
      // The lock screen writes them on its buttons.
      rewindInterval: Duration(seconds: player.settings.back),
      fastForwardInterval: Duration(seconds: player.settings.forward),
      androidBrowsableRootExtras: const {
        AndroidContentStyle.supportedKey: true,
        AndroidContentStyle.browsableHintKey:
            AndroidContentStyle.listItemHintValue,
        AndroidContentStyle.playableHintKey:
            AndroidContentStyle.listItemHintValue,
      },
    ),
  );

  void _show() {
    final p = player, now = p.now;
    if (now == null) {
      if (_shown.isNotEmpty) {
        _shown = '';
        mediaItem.add(null);
        playbackState.add(PlaybackState());
      }
      return;
    }
    final (from, to) = p.stretch;
    final chapter = p.chapter?.title ?? '';
    final key = '${now.id}|$from|$to|$chapter|$_art';
    if (key != _shown) {
      final fresh = !_shown.startsWith('${now.id}|');
      if (fresh) {
        _art = null;
        unawaited(_findArt(now.id));
      }
      _shown = '${now.id}|$from|$to|$chapter|$_art';
      mediaItem.add(
        MediaItem(
          id: now.id,
          title: chapter.isEmpty || p.settings.whole ? now.title : chapter,
          album: now.title,
          artist: chapter.isEmpty || p.settings.whole ? now.author : now.title,
          duration: _duration(to - from),
          artUri: _art,
        ),
      );
    }
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.rewind,
          p.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.fastForward,
        ],
        systemActions: {
          MediaAction.seek,
          // Apple's headphones only send what was asked for. Android would show
          // these in place of the skip buttons, and sends them anyway.
          if (_apple) ...{MediaAction.skipToNext, MediaAction.skipToPrevious},
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: p.loading
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready,
        playing: p.playing,
        updatePosition: _duration(p.position.value - from),
        speed: p.speed,
      ),
    );
  }

  Future<void> _findArt(String id) async {
    final art = await artFile();
    if (art == null || player.now?.id != id) return;
    _art = art;
    _show();
  }

  static Duration _duration(double s) =>
      Duration(milliseconds: (s < 0 ? 0 : s * 1000).round());

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> stop() => player.close();
  @override
  Future<void> seek(Duration position) =>
      player.seek(player.stretch.$1 + position.inMilliseconds / 1000);
  @override
  Future<void> rewind() => player.skip(-player.settings.back);
  @override
  Future<void> fastForward() => player.skip(player.settings.forward);

  // What two and three presses on a headphone send.
  @override
  Future<void> skipToNext() => _press(player.settings.nextPress, next: true);
  @override
  Future<void> skipToPrevious() =>
      _press(player.settings.previousPress, next: false);

  Future<void> _press(Press what, {required bool next}) => switch (what) {
    Press.skip => next ? fastForward() : rewind(),
    Press.chapter when player.chapters.length > 1 =>
      next ? player.nextChapter() : player.previousChapter(),
    Press.chapter => next ? fastForward() : rewind(),
    Press.episode => player.playNext(),
    Press.bookmark => player.addBookmark(),
    Press.none => Future.value(),
  };

  // Cars

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async => _browser.children(parentMediaId);

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) => _browser.play(mediaId);

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async => _browser.search(query);

  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) =>
      _browser.playWords(query);
}
