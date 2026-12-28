import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show DefaultMaterialLocalizations, ThemeMode;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'app.dart';
import 'data/files.dart';
import 'data/secrets.dart';
import 'data/storage.dart';
import 'device/device.dart';
import 'player/engine.dart';
import 'player/system.dart';
import 'player/video.dart';
import 'reader/keys.dart';
import 'servers/through.dart';
import 'ui/edges.dart';
import 'ui/eink.dart';
import 'ui/fades.dart';
import 'ui/home.dart';
import 'ui/keys.dart';
import 'ui/podcast_pages.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _licences();
  if (kIsWeb) unawaited(BrowserContextMenu.disableContextMenu());
  if (kIsWeb) _staysUpright();
  if (!await claimStorage()) return runApp(const _OtherTab());
  if (kIsWeb) {
    const secrets = KeychainSecrets(), name = 'server-password';
    final way = through = Through(
      http.Client(),
      Uri.base.resolve('.').replace(query: null).removeFragment(),
      password: () => secrets.read(name),
      keep: (password) => secrets.write(name, password),
    );
    await way.find();
    if (way.way == Way.locked) {
      final open = Completer<void>();
      runApp(_Locked(way, open.complete));
      await open.future;
    }
  }
  final services = _services(SwitchingEngine(JustAudioEngine()));
  await services.load();
  runApp(CadenceApp(services));
  // None of these keeps the shelves waiting.
  services.device.listen(
    onOpen: (what) => _open(services, what),
    onRefresh: () async {
      await services.refresh();
      await services.flush();
    },
  );
  unawaited(
    SystemControls.start(services.player, services.files, () async {
      final cover = services.player.cover;
      return cover == null ? null : services.covers.file(cover);
    }).then((_) {}, onError: (Object e) => debugPrint('Controls: $e')),
  );
  unawaited(services.refresh());
  unawaited(services.finishDownloads());
  // The Mac and the web are open for days.
  Timer.periodic(const Duration(minutes: 30), (_) => services.refresh());
}

/// A phone does not turn. The apps have it in their projects; a browser can be
/// asked, and does it for an app that was put on the home screen.
void _staysUpright() {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  if ((view.physicalSize / view.devicePixelRatio).shortestSide >= 600) return;
  unawaited(
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp])
        .then((_) {}, onError: (Object _) {}),
  );
}

Services _services(AudioEngine engine) {
  final storage = createStorage();
  return Services(
    storage: storage,
    secrets: systemSecrets(storage),
    files: createFiles(),
    client: through ?? http.Client(),
    device: Device.here(),
    engine: engine,
  );
}

/// Runs without a screen, when an iPhone wakes a closed app to look for new
/// episodes. See AppDelegate.swift.
@pragma('vm:entry-point')
Future<void> lookForEpisodes() async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = _services(NoEngine());
  try {
    await services.load();
    await services.refresh();
    // New downloads are handed to the system in a moment.
    await Future<void>.delayed(const Duration(seconds: 2));
    await services.flush();
  } finally {
    await services.device.done();
  }
}

/// Opens what a notice tells of, once there is a screen to open it on.
void _open(Services services, String what, [int tries = 40]) {
  final cut = what.indexOf(':'), id = what.substring(cut + 1);
  final pods = services.podcasts;
  final page = switch (what.substring(0, cut)) {
    'episode' => switch (pods.episode(id)) {
      final e? => EpisodePage(e),
      null => null,
    },
    _ => switch (pods.show(id)) {
      final s? => ShowScreen(s),
      null => null,
    },
  };
  if (page != null && Home.openOver(page) || tries == 0) return;
  Timer(
    const Duration(milliseconds: 250),
    () => _open(services, what, tries - 1),
  );
}

/// What the app is made of, shown under Settings, Licences.
void _licences() {
  LicenseRegistry.addLicense(() async* {
    for (final (name, file) in const [
      ('Cadence', 'LICENSE'),
      ('Cadence, parts by others', 'NOTICE.md'),
      ('Absorb', 'LICENSES/GPL-3.0.txt'),
      ('Source Serif, Inter', 'assets/fonts/LICENSE.txt'),
      ('Fonts for reading', 'assets/reading/LICENSE.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString(file));
    }
  });
}

class CadenceApp extends StatefulWidget {
  const CadenceApp(this.services, {super.key, this.home});
  final Services services;

  /// Instead of the tabs, to show one screen in a test.
  final Widget? home;

  @override
  State<CadenceApp> createState() => _CadenceAppState();
}

class _CadenceAppState extends State<CadenceApp> {
  late final AppLifecycleListener _life;
  DateTime _refreshed = DateTime.now();

  @override
  void initState() {
    super.initState();
    final s = widget.services;
    volumeTurns = () => s.settings.volumeKeys && !s.player.playing;
    HardwareKeyboard.instance.addHandler(_onKey);
    _life = AppLifecycleListener(
      onHide: () {
        widget.services.library.rest();
        widget.services.podcasts.rest();
        widget.services.covers.rest();
        unawaited(widget.services.flush());
      },
      onResume: () {
        widget.services.library.tryAgain();
        widget.services.podcasts.tryAgain();
        widget.services.covers.tryAgain();
        if (DateTime.now().difference(_refreshed).inMinutes < 10) return;
        _refreshed = DateTime.now();
        unawaited(widget.services.refresh());
      },
      onExitRequested: () async {
        await widget.services.flush();
        return ui.AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _life.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent e) =>
      widget.services.settings.paper && ListPages.onKey(e) ||
      Keys.onKey(e, widget.services);

  @override
  Widget build(BuildContext context) {
    // Android wakes the app without a screen to look for new episodes.
    if (MediaQuery.sizeOf(context).isEmpty) return const SizedBox();
    final s = widget.services.settings;
    return App(
      services: widget.services,
      child: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final brightness = switch (s.theme) {
            _ when s.paper => Brightness.light,
            ThemeMode.light => Brightness.light,
            ThemeMode.dark => Brightness.dark,
            ThemeMode.system => MediaQuery.platformBrightnessOf(context),
          };
          return CupertinoApp(
            title: 'Cadence',
            debugShowCheckedModeBanner: false,
            theme: themeOf(brightness, eink: s.paper),
            // The licence page is Material's.
            localizationsDelegates: const [
              DefaultCupertinoLocalizations.delegate,
              DefaultMaterialLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
            ],
            scrollBehavior: Scrolls(pages: s.paper),
            builder: (context, child) {
              paintAround(
                themeOf(brightness, eink: s.paper).scaffoldBackgroundColor,
              );
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: barsOn(brightness),
                child: ValueListenableBuilder(
                  valueListenable: screenEdges,
                  builder: (context, edges, child) {
                    final media = MediaQuery.of(context);
                    return MediaQuery(
                      data: media.copyWith(
                        disableAnimations: s.paper ? true : null,
                        padding: edges == null
                            ? null
                            : media.viewInsets.bottom > 0
                            ? edges.copyWith(bottom: 0)
                            : edges,
                        viewPadding: edges,
                      ),
                      child: child!,
                    );
                  },
                  child: Eink(
                    on: s.paper,
                    child: Fades(brightness, still: s.paper, child: child!),
                  ),
                ),
              );
            },
            home: widget.home ?? Home.create(),
          );
        },
      ),
    );
  }
}

/// Asks for the password of Cadence's own server, once in every browser.
class _Locked extends StatefulWidget {
  const _Locked(this.way, this.onOpen);
  final Through way;
  final VoidCallback onOpen;
  @override
  State<_Locked> createState() => _LockedState();
}

class _LockedState extends State<_Locked> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false, _wrong = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy || _text.text.isEmpty) return;
    setState(() => _busy = true);
    bool? ok;
    try {
      ok = await widget.way.unlock(_text.text);
    } on Exception {
      // Said below.
    }
    if (ok ?? false) return widget.onOpen();
    if (mounted) {
      _text.clear();
      _focus.requestFocus();
      setState(() {
        _busy = false;
        _wrong = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => CupertinoApp(
    title: 'Cadence',
    debugShowCheckedModeBanner: false,
    theme: themeOf(MediaQuery.platformBrightnessOf(context)),
    home: Builder(
      builder: (context) => CupertinoPageScaffold(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Column(
                children: [
                  Text('Cadence', style: context.headline),
                  const SizedBox(height: 20),
                  CupertinoTextField(
                    controller: _text,
                    focusNode: _focus,
                    placeholder: 'Password',
                    obscureText: true,
                    autofocus: true,
                    autofillHints: const [AutofillHints.password],
                    padding: const EdgeInsets.all(13),
                    style: context.body,
                    decoration: BoxDecoration(
                      color: context.colors.fill,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    onSubmitted: (_) => _go(),
                  ),
                  const SizedBox(height: 12),
                  PillButton('Open', busy: _busy, wide: true, onTap: _go),
                  if (_wrong)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(
                        'That did not work. Check the password.',
                        style: context.note.copyWith(color: red),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A second browser tab would write its older data over the first one's.
class _OtherTab extends StatelessWidget {
  const _OtherTab();

  @override
  Widget build(BuildContext context) => CupertinoApp(
    title: 'Cadence',
    debugShowCheckedModeBanner: false,
    theme: themeOf(MediaQuery.platformBrightnessOf(context)),
    home: Builder(
      builder: (context) => CupertinoPageScaffold(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Text(
              'Cadence is open in another tab.\nClose that one, then load this '
              'page again.',
              textAlign: TextAlign.center,
              style: context.body.copyWith(height: 1.5),
            ),
          ),
        ),
      ),
    ),
  );
}
