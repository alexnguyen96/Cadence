import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode, showLicensePage;
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/settings.dart';
import '../podcasts/ads/sources.dart';
import '../podcasts/choices.dart';
import '../servers/api.dart';
import 'eink.dart';
import 'keys.dart';
import 'player.dart';
import 'pocketcasts_page.dart';
import 'sections_page.dart';
import 'servers.dart';
import 'show_settings.dart' show effectRows, switchNotices;
import 'theme.dart';
import 'widgets.dart';

const _source = 'https://github.com/alexnguyen96/Cadence';

Future<void> openSettings(BuildContext context) =>
    showPages(context, const _Root());

Future<void> openServer(BuildContext context, Account a) =>
    showPages(context, _AccountPage(a.id, root: true));

Future<void> openSignIn(BuildContext context, {Account? again}) =>
    showSheet<void>(context, (_) => SignInSheet(again: again));

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), s = app.settings, lib = app.library;
    return ListenableBuilder(
      listenable: Listenable.merge([s, lib, app.podcasts, app.downloads]),
      builder: (context, _) => SheetPage('Settings', root: true, [
        Group(
          title: 'Servers',
          children: [
            for (final a in lib.accounts)
              if (a.kind != ServerKind.device)
                GroupRow(
                  lib.nameOf(a),
                  leading: HealthDot(Health.of(lib, a)),
                  about: ServerSign.stateOf(context, a),
                  onTap: () => push(context, _AccountPage(a.id)),
                ),
            GroupRow('Add a Server…', onTap: () => openSignIn(context)),
          ],
        ),
        Group(
          title: 'Player',
          children: [
            GroupRow(
              'Player Colour',
              value: (s.paper ? s.look.onPaper : s.look).label,
              onTap: () => push(context, const _LookPage()),
            ),
            Pick(
              'Skip Back',
              {
                for (final n in const [5, 10, 15, 30, 45, 60]) n: '$n seconds',
              },
              s.back,
              (v) => s.back = v,
            ),
            Pick(
              'Skip Forward',
              {
                for (final n in const [5, 10, 15, 30, 45, 60]) n: '$n seconds',
              },
              s.forward,
              (v) => s.forward = v,
            ),
            SwitchRow(
              'Slider Covers the Whole Book',
              s.whole,
              (v) => s.whole = v,
              about: 'Instead of the chapter. The lock screen too.',
            ),
            GroupRow(
              'Headphones and Keyboards',
              onTap: () => push(context, const _PressPage()),
            ),
            if (onDesk)
              GroupRow('Keyboard Shortcuts', onTap: () => showKeys(context)),
          ],
        ),
        Group(
          title: 'Podcasts',
          children: [
            GroupRow(
              'Ads and Sponsors',
              value: s.findsAds || s.findsSponsors ? 'On' : 'Off',
              onTap: () => push(context, const _AdsPage()),
            ),
            GroupRow(
              'Pocket Casts',
              leading: app.podcasts.pocketCasts.isSignedIn
                  ? HealthDot(Health.ofPocketCasts(app.podcasts))
                  : null,
              value: app.podcasts.pocketCasts.isSignedIn
                  ? app.podcasts.account ?? 'Signed in'
                  : 'Sign In',
              onTap: () => push(context, const PocketCastsPage()),
            ),
            GroupRow(
              'Playing',
              about: 'Speed, silence, volume, what comes next',
              onTap: () => push(context, const _PlayingPage()),
            ),
            GroupRow(
              'Archive and Downloads',
              onTap: () => push(context, const _KeepingPage()),
            ),
            if (app.podcasts.onNew != null)
              SwitchRow(
                'Notify Me of New Episodes',
                s.notify,
                (v) => switchNotices(context, v),
                about: 'For shows that have it on in their settings',
              ),
          ],
        ),
        Group(
          title: 'Sections',
          footer: 'What these pages show, and in which order.',
          children: [
            for (final (title, page, all) in [
              ('Home', 'now', Section.forReading),
              ('Books', 'books', Section.forBooks),
              ('Audiobooks', 'audio', Section.forAudio),
            ])
              GroupRow(
                title,
                onTap: () => push(context, SectionsPage(title, page, all)),
              ),
          ],
        ),
        Group(
          title: 'Appearance',
          footer: s.paper
              ? 'Made for e-ink: plain black on white, and nothing moves. '
                    'Lists turn page by page. If old pages shine through, clear '
                    'the screen now and then.'
              : 'Paper Mode is for e-ink screens: plain black on white, and '
                    'nothing moves.',
          children: [
            if (!s.paper)
              Pick(
                'Appearance',
                const {
                  ThemeMode.system: 'Automatic',
                  ThemeMode.light: 'Light',
                  ThemeMode.dark: 'Dark',
                },
                s.theme,
                (v) => s.theme = v,
              ),
            GroupRow(
              'Tabs',
              about: 'Which ones show, their order and names',
              onTap: () => push(context, const TabsPage()),
            ),
            SwitchRow('Paper Mode', s.paper, (v) => s.paper = v),
            if (s.paper)
              Pick(
                'Clear the Screen',
                const {
                  0: 'Off',
                  1: 'Every Page',
                  5: 'Every 5 Pages',
                  10: 'Every 10 Pages',
                  20: 'Every 20 Pages',
                },
                s.flash,
                (v) => s.flash = v,
                about: 'Black for a moment while reading',
              ),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              SwitchRow(
                'Volume Buttons Turn Pages',
                s.volumeKeys,
                (v) => s.volumeKeys = v,
                about: 'In books, and in lists on paper, while nothing plays',
              ),
          ],
        ),
        Group(
          title: 'Storage',
          children: [
            GroupRow(
              'Downloads and Caches',
              value: bytes(app.downloads.size),
              onTap: () => push(context, const _StoragePage()),
            ),
          ],
        ),
        Group(
          title: 'About',
          children: [
            const GroupRow('Version', value: appVersion),
            GroupRow(
              'Source Code',
              onTap: () => launchUrl(
                Uri.parse(_source),
                mode: LaunchMode.externalApplication,
              ),
            ),
            GroupRow(
              'Licences',
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Cadence',
                applicationVersion: appVersion,
                useRootNavigator: true,
              ),
            ),
          ],
        ),
      ]),
    );
  }
}

class _PressPage extends StatelessWidget {
  const _PressPage();

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => SheetPage('Headphones and Keyboards', [
        Group(
          footer:
              'On most headphones, two presses mean the next track and three '
              'the one before.',
          children: [
            Pick(
              'Next Track',
              {
                for (final p in Press.values)
                  p: p == Press.skip ? 'Skip Forward' : p.label,
              },
              s.nextPress,
              (v) => s.nextPress = v,
            ),
            Pick(
              'Previous Track',
              {
                for (final p in Press.values)
                  if (p != Press.episode)
                    p: p == Press.skip ? 'Skip Back' : p.label,
              },
              s.previousPress,
              (v) => s.previousPress = v,
            ),
          ],
        ),
      ]),
    );
  }
}

class _LookPage extends StatelessWidget {
  const _LookPage();

  @override
  Widget build(BuildContext context) => const SheetPage('Player Colour', [
    Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 14), child: LookChoice()),
    _LookNote(),
  ]);
}

class _LookNote extends StatelessWidget {
  const _LookNote();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 28),
    child: Text(
      'All but the last paint the player, the small player and their lists in '
      'two colours only: one ground, one ink.',
      style: context.note.copyWith(height: 1.4),
    ),
  );
}

class _AdsPage extends StatelessWidget {
  const _AdsPage();

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), s = app.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => SheetPage('Ads and Sponsors', [
        const Group(
          title: 'What is skipped, and when',
          footer:
              'To skip inserted ads, download the full episode first. They are '
              'different every time, and only all of it tells them apart. This '
              'works for MP3, which nearly all podcasts are.',
          children: [
            _When(
              'Downloaded',
              'Inserted ads, sponsors and the rest below. If the episode is '
                  'playing already, it goes on in the file.',
              CupertinoIcons.cloud_download,
            ),
            _When(
              'Streaming',
              'Sponsors and the rest below, if listeners marked them in '
                  'SponsorBlock, or the chapters or the transcript name them. '
                  'Inserted ads play.',
              CupertinoIcons.antenna_radiowaves_left_right,
            ),
          ],
        ),
        Group(
          footer:
              '“Ask” shows a button when one comes. “Only Show” marks it on '
              'the bar. Nothing is ever cut from the file, so times match '
              'your other apps.',
          children: [
            for (final p in Piece.values)
              Pick<Passing>(
                p.label,
                {for (final v in Passing.values) v: v.label},
                s.passing(p),
                (v) => s.pass(p, v),
                about: p.about,
              ),
          ],
        ),
        Group(
          children: [
            Pick<int>(
              'Shortest to Skip',
              {
                for (final n in const [0, 5, 10, 15, 30])
                  n: n == 0 ? 'Any Length' : '$n seconds',
              },
              s.shortest,
              (v) => s.shortest = v,
              about: 'Of sponsors and the rest, not of inserted ads',
            ),
            GroupRow(
              'Find More Episodes',
              about: 'With your own YouTube or Spotify key',
              onTap: () => push(context, const _KeysPage()),
            ),
          ],
        ),
        Group(
          footer:
              'Ads differ from download to download, the show does not. A '
              'second copy finds more, and takes twice the data.',
          children: [
            SwitchRow(
              'Compare with a Second Copy',
              s.secondCopy,
              (v) => s.secondCopy = v,
            ),
          ],
        ),
      ]),
    );
  }
}

/// What happens to ads in one way of listening.
class _When extends StatelessWidget {
  const _When(this.title, this.text, this.icon);
  final String title;
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 21, color: context.colors.ink),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.label),
              const SizedBox(height: 2),
              Text(text, style: context.note.copyWith(height: 1.35)),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The keys for searching YouTube and Spotify.
class _KeysPage extends StatefulWidget {
  const _KeysPage();
  @override
  State<_KeysPage> createState() => _KeysPageState();
}

class _KeysPageState extends State<_KeysPage> {
  final _youtube = TextEditingController();
  final _spotify = TextEditingController();
  final _secret = TextEditingController();
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(
      SearchKeys.read(App.of(context).podcasts.secrets).then((k) {
        if (!mounted) return;
        _youtube.text = k.youtube;
        _spotify.text = k.spotify;
        _secret.text = k.secret;
      }),
    );
  }

  @override
  void dispose() {
    _youtube.dispose();
    _spotify.dispose();
    _secret.dispose();
    super.dispose();
  }

  void _save() => unawaited(
    SearchKeys(
      youtube: _youtube.text.trim(),
      spotify: _spotify.text.trim(),
      secret: _secret.text.trim(),
    ).write(App.of(context).podcasts.secrets),
  );

  @override
  Widget build(BuildContext context) => SheetPage('Find More Episodes', [
    Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
      child: Text(
        'SponsorBlock knows an episode by its YouTube video or its Spotify '
        'page. Cadence follows the links in the notes and on the episode’s own '
        'page. With a key of yours it can also search for them; the names of '
        'the show and the episode are sent then. Keys stay in this device’s '
        'key storage.',
        style: context.small.copyWith(color: context.colors.dim, height: 1.4),
      ),
    ),
    Group(
      title: 'YouTube Data API',
      footer:
          'Free, from console.cloud.google.com: switch on “YouTube Data API '
          'v3” and make an API key. It is good for about 100 episodes a day.',
      children: [_field(_youtube, 'API Key')],
    ),
    Group(
      title: 'Spotify',
      footer:
          'Free, from developer.spotify.com: make an app, and copy its two '
          'codes.',
      children: [
        _field(_spotify, 'Client ID'),
        _field(_secret, 'Client Secret', hidden: true),
      ],
    ),
  ]);

  Widget _field(TextEditingController c, String hint, {bool hidden = false}) =>
      CupertinoTextField.borderless(
        controller: c,
        placeholder: hint,
        obscureText: hidden,
        autocorrect: false,
        enableSuggestions: false,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        style: context.body,
        onChanged: (_) => _save(),
      );
}

class _PlayingPage extends StatelessWidget {
  const _PlayingPage();

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), s = app.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => SheetPage('Playing', [
        Group(
          title: 'For all shows without their own',
          footer: app.player.engine.shapes
              ? null
              : 'Trimming and boost work on downloaded MP3 files. Streams play '
                    'as they come.',
          children: effectRows(
            speed: s.usualSpeed(podcast: true),
            trim: s.trim,
            boost: s.boost,
            onSpeed: (v) => s.setUsualSpeed(v, podcast: true),
            onTrim: (v) => s.trim = v,
            onBoost: (v) => s.boost = v,
          ),
        ),
        Group(
          title: 'Up Next',
          children: [
            SwitchRow(
              'Play Up Next on Tap',
              s.tapPlays,
              (v) => s.tapPlays = v,
              about:
                  'Off, a tap shows the episode and what can be done with it',
            ),
            SwitchRow(
              'Misclick Protection',
              s.guardsLine,
              (v) => s.guardsLine = v,
              about:
                  'With all of Up Next selected, it cannot be removed, '
                  'archived or marked as played',
            ),
            SwitchRow(
              'Shuffle',
              s.shuffles,
              (v) => s.shuffles = v,
              about: 'Any of them follows. Their order stays as it is',
            ),
            SwitchRow(
              'Go On with the List',
              s.autoplay,
              (v) => s.autoplay = v,
              about:
                  'Plays the next one where you started, once Up Next is '
                  'empty',
            ),
          ],
        ),
        Group(
          children: [
            SwitchRow(
              'Rewind after a Pause',
              s.rewinds,
              (v) => s.rewinds = v,
              about: 'Up to 30 seconds, the longer you were away. Books too',
            ),
          ],
        ),
      ]),
    );
  }
}

class _KeepingPage extends StatelessWidget {
  const _KeepingPage();

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), s = app.settings, pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([s, pods]),
      builder: (context, _) => SheetPage('Archive and Downloads', [
        Group(
          title: 'Archive',
          footer:
              'Archived episodes stay with their show but leave every list, '
              'and their downloads go. Shows can have rules of their own.',
          children: [
            Pick(
              'Played',
              {for (final a in AfterPlayed.values) a: a.label},
              s.afterPlayed,
              (v) => s.afterPlayed = v,
            ),
            Pick(
              'Not Touched',
              {for (final a in Inactive.values) a: a.label},
              s.inactive,
              (v) => s.inactive = v,
            ),
            SwitchRow(
              'Starred Ones Too',
              s.archiveStarred,
              (v) => s.archiveStarred = v,
            ),
          ],
        ),
        Group(
          title: 'Automatic Downloads',
          footer: 'Shows can keep episodes offline too; see their settings.',
          children: [
            Pick(
              'From Up Next',
              {
                0: 'Off',
                for (final n in const [1, 3, 5, 10, 20])
                  n: n == 1 ? 'The First' : 'First $n',
              },
              s.keepUpNext,
              (v) {
                s.keepUpNext = v;
                unawaited(pods.keepOffline());
              },
            ),
            if (!kIsWeb)
              SwitchRow('Only on Wi-Fi', s.wifiOnly, (v) => s.wifiOnly = v),
          ],
        ),
      ]),
    );
  }
}

class _AccountPage extends StatefulWidget {
  const _AccountPage(this.id, {this.root = false});
  final String id;
  final bool root;
  @override
  State<_AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<_AccountPage> {
  Future<List<ServerLibrary>>? _libraries;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _libraries ??=
        App.of(context).library.servers[widget.id]?.libraries() ??
        Future.value(const []);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final a = lib.accounts.where((a) => a.id == widget.id).firstOrNull;
        if (a == null) return const SheetPage('', []);
        final count = lib.books.where((b) => b.account == a.id).length;
        return SheetPage(lib.nameOf(a), root: widget.root, [
          if (lib.troubleOf(a) case final p?) Problem(p),
          Group(
            children: [
              GroupRow('Address', value: a.url),
              GroupRow('Signed in as', value: a.user),
              GroupRow('Books', value: '$count'),
            ],
          ),
          FutureBuilder(
            future: _libraries,
            builder: (context, snap) {
              final all = snap.data ?? const <ServerLibrary>[];
              return all.isEmpty
                  ? const SizedBox()
                  : Group(
                      title: 'Libraries',
                      children: [
                        for (final l in all)
                          SwitchRow(
                            l.name,
                            !a.hidden.contains(l.id),
                            (v) => lib.hide(a, l.id, !v),
                            about: l.podcasts ? 'Podcasts' : null,
                          ),
                      ],
                    );
            },
          ),
          Group(
            children: [
              GroupRow(
                'Look for New Books',
                chevron: false,
                trailing: lib.syncing.contains(a.id) ? const Spinner() : null,
                onTap: () => lib.sync(only: a.id),
              ),
              if (lib.problems.containsKey(a.id))
                GroupRow(
                  'Sign In Again…',
                  onTap: () => openSignIn(context, again: a),
                ),
            ],
          ),
          Group(
            children: [
              GroupRow(
                'Sign Out…',
                destructive: true,
                onTap: () async {
                  if (!await confirm(
                    context,
                    'Sign out of ${a.serverName}?',
                    'Its books and downloads leave this device. What the '
                        'server knows stays there.',
                    'Sign Out',
                  )) {
                    return;
                  }
                  if (app.player.now case final now?
                      when now.id.startsWith('${a.id}:')) {
                    await app.player.close();
                  }
                  if (context.mounted) Navigator.pop(context);
                  await lib.signOut(a);
                },
              ),
            ],
          ),
        ]);
      },
    );
  }
}

class _StoragePage extends StatefulWidget {
  const _StoragePage();
  @override
  State<_StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<_StoragePage> {
  int? _covers;
  bool _counted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_counted) unawaited(_count());
  }

  Future<void> _count() async {
    _counted = true;
    final n = await App.of(context).files.size('covers');
    if (mounted) setState(() => _covers = n);
  }

  /// A row that clears all of one kind, but not what plays: its file is open.
  Widget _clear(
    BuildContext context,
    String kind,
    String title,
    String unit,
    String footer,
  ) {
    final app = App.of(context), d = app.downloads;
    final keys = [
      for (final k in d.keys)
        // Files opened from the device are the only copy.
        if (k.startsWith('$kind:') && !k.startsWith('$kind:$_device')) k,
    ];
    final size = keys.fold(0, (n, k) => n + d[k]!.size);
    return GroupRow(
      'Clear $title…',
      about: keys.isEmpty
          ? 'Nothing to clear'
          : '${plural(keys.length, unit)}, ${bytes(size)}',
      destructive: keys.isNotEmpty,
      chevron: false,
      onTap: keys.isEmpty
          ? null
          : () async {
              final open = '$kind:${app.player.now?.id}';
              final some = [
                for (final k in keys)
                  if (k != open) k,
              ];
              if (some.isEmpty) return say(context, 'It is playing right now');
              if (!await confirm(
                context,
                'Clear $title?',
                '${bytes(some.fold(0, (n, k) => n + (d[k]?.size ?? 0)))} '
                    'will be free. $footer',
                'Clear',
              )) {
                return;
              }
              for (final k in some) {
                await d.remove(k);
              }
              if (context.mounted) say(context, '$title cleared');
            },
    );
  }

  static final _device = '${Account.device.id}:';

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), d = app.downloads;
    return ListenableBuilder(
      listenable: d,
      builder: (context, _) {
        final rows = <(String, String, int)>[];
        for (final k in d.keys) {
          final cut = k.indexOf(':');
          final kind = k.substring(0, cut), id = k.substring(cut + 1);
          final title = kind == 'episode'
              ? app.podcasts.episode(id)?.title
              : app.library.book(id)?.title;
          if (id.startsWith(_device)) continue;
          rows.add((
            k,
            title ?? 'Something no longer in the library',
            d[k]!.size,
          ));
        }
        rows.sort((a, b) => b.$3.compareTo(a.$3));
        return SheetPage('Downloads and Caches', [
          Group(
            title: 'Clear',
            footer:
                'Your places, bookmarks and what was played stay. So does what '
                'is playing.${app.settings.keepUpNext > 0 ? ' Episodes in Up '
                          'Next are downloaded again, as set under Archive and '
                          'Downloads.' : ''}',
            children: [
              _clear(
                context,
                'episode',
                'Podcasts',
                'episode',
                'Episodes can be downloaded again.',
              ),
              _clear(
                context,
                'audio',
                'Audiobooks',
                'audiobook',
                'Audiobooks still play from your server, and can be downloaded '
                    'again.',
              ),
              GroupRow(
                'Clear Covers',
                about: switch (_covers) {
                  null => null,
                  0 => 'Nothing to clear',
                  final n => bytes(n),
                },
                destructive: _covers != 0,
                chevron: false,
                onTap: _covers == 0
                    ? null
                    : () async {
                        await app.files.clear('covers');
                        await _count();
                        if (context.mounted) say(context, 'Covers cleared');
                      },
              ),
            ],
          ),
          Group(
            title: 'Downloads, ${bytes(d.size)}',
            footer: rows.isEmpty && d.size > 0
                ? 'What is left are the files you opened from this device.'
                : null,
            children: [
              if (rows.isEmpty) const GroupRow('None'),
              for (final (key, title, size) in rows)
                GroupRow(
                  title,
                  about: bytes(size),
                  trailing: IconTap(
                    CupertinoIcons.trash,
                    label: 'Remove $title',
                    size: 18,
                    room: 36,
                    color: context.colors.dim,
                    onTap: () => d.remove(key),
                  ),
                ),
              if (rows.isNotEmpty)
                GroupRow(
                  'Remove All…',
                  destructive: true,
                  onTap: () async {
                    if (!await confirm(
                      context,
                      'Remove all downloads?',
                      'Everything can be downloaded again.',
                      'Remove',
                    )) {
                      return;
                    }
                    for (final (key, _, _) in rows) {
                      await d.remove(key);
                    }
                  },
                ),
            ],
          ),
        ]);
      },
    );
  }
}

/// Connects a server.
class SignInSheet extends StatefulWidget {
  const SignInSheet({super.key, this.again});
  final Account? again;
  @override
  State<SignInSheet> createState() => _SignInSheetState();
}

class _SignInSheetState extends State<SignInSheet> {
  late ServerKind _kind = widget.again?.kind ?? ServerKind.audiobookshelf;
  late final _url = TextEditingController(text: widget.again?.url),
      _user = TextEditingController(text: widget.again?.user),
      _password = TextEditingController();
  bool _busy = false, _key = false;
  String? _problem;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await App.of(context).library
          .signIn(_kind, _url.text, _key ? '' : _user.text, _password.text);
      if (mounted) Navigator.pop(context);
      return;
    } on ServerException catch (e) {
      _problem = e.isOffline && kIsWeb
          ? '${e.message} In a browser, the server must also allow this page '
                'to talk to it.'
          : e.message;
    } on FormatException catch (e) {
      _problem = e.message;
    } catch (e) {
      debugPrint('$e');
      _problem =
          'The server answered in a way Cadence does not know. Is the '
          'address right?';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final abs = _kind == ServerKind.audiobookshelf;
    Widget line() => Container(
      height: .5,
      margin: const EdgeInsets.only(left: 16),
      color: context.colors.hair,
    );
    return Column(
      children: [
        const SheetBar('Connect a Server', done: 'Cancel'),
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(
              top: 8,
              bottom: 24 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                child: Choice<ServerKind>(
                  value: _kind,
                  options: const {
                    ServerKind.audiobookshelf: 'Audiobookshelf',
                    ServerKind.bookorbit: 'BookOrbit',
                  },
                  onChanged: (k) => setState(() => _kind = k),
                ),
              ),
              Group(
                footer: abs
                    ? 'The address you open Audiobookshelf at, such as '
                          'books.example.com or 192.168.1.20:13378.'
                    : 'The address you open BookOrbit at, such as '
                          'books.example.com or 192.168.1.20:3000.',
                children: [
                  AutofillGroup(
                    child: Column(
                      children: [
                        Field(
                          _url,
                          'Address',
                          type: TextInputType.url,
                          autofocus: widget.again == null,
                        ),
                        line(),
                        if (!_key) ...[
                          Field(
                            _user,
                            'Username',
                            fills: const [AutofillHints.username],
                          ),
                          line(),
                        ],
                        Field(
                          _password,
                          _key ? 'API key' : 'Password',
                          obscure: true,
                          last: true,
                          fills: _key ? null : const [AutofillHints.password],
                          onSubmitted: (_) => _signIn(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_problem != null) Problem(_problem!),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: PillButton(
                  'Connect',
                  wide: true,
                  busy: _busy,
                  onTap: _signIn,
                ),
              ),
              Tap(
                padding: const EdgeInsets.only(top: 14),
                minSize: 44,
                onTap: () => setState(() => _key = !_key),
                child: Text(
                  _key
                      ? 'Use a username and password'
                      : 'Use an API key instead',
                  style: context.small,
                ),
              ),
              if (_key && !abs)
                Padding(
                  padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
                  child: Text(
                    'BookOrbit makes keys that can only read, unless “Read '
                    'and write” is chosen. With one that can only read, your '
                    'progress stays on this device.',
                    textAlign: TextAlign.center,
                    style: context.note,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
