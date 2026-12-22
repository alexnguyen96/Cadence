import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/storage.dart';
import 'services/services.dart';
import 'ui/common/app_scope.dart';
import 'ui/common/kit.dart';
import 'ui/lock_gate.dart';
import 'ui/onboarding.dart';
import 'ui/shell.dart';
import 'ui/common/theme.dart';
import 'ui/common/paper.dart';

Future<void> main() async {
  CadenceBinding.ensureInitialized();
  // Its own menu would cover the app's.
  if (kIsWeb) await BrowserContextMenu.disableContextMenu();
  if (!await claimStorage()) return runApp(const _OtherTab());
  final services = Services(storage: createStorage());
  runApp(CadenceApp(services));
  await services.start();
}

class CadenceApp extends StatefulWidget {
  const CadenceApp(this.services, {super.key});
  final Services services;
  @override
  State<CadenceApp> createState() => _CadenceAppState();
}

class _CadenceAppState extends State<CadenceApp> {
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onResume: widget.services.resumed,
      onHide: widget.services.saveNow,
    );
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppScope(
    services: widget.services,
    child: Builder(
      builder: (context) {
        final store = context.store;
        final accent = store.setting<String>('accent') ?? 'brick';
        Paper.read(store, widget.services.focus);
        return MaterialApp(
          title: 'Cadence',
          debugShowCheckedModeBanner: false,
          scrollBehavior: Paper.isOn
              ? const PaperScroll()
              : const PointerScroll(),
          themeMode: switch (store.setting<String>('theme')) {
            _ when Paper.isOn => ThemeMode.light,
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          theme: cadenceTheme(Brightness.light, accent: accent),
          darkTheme: cadenceTheme(Brightness.dark, accent: accent),
          highContrastTheme: cadenceTheme(
            Brightness.light,
            accent: accent,
            highContrast: true,
          ),
          highContrastDarkTheme: cadenceTheme(
            Brightness.dark,
            accent: accent,
            highContrast: true,
          ),
          themeAnimationDuration: Paper.isOn ? Duration.zero : Motion.state,
          builder: (context, child) => Paper.wrap(
            context,
            // For pages without an app bar.
            AnnotatedRegion(
              value: context.isDark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark,
              child: LockGate(child: DismissKeyboard(child: child!)),
            ),
          ),
          home: !store.isLoaded
              ? const Scaffold()
              : store.mode == 'signed_out'
              ? const Onboarding()
              : const Shell(),
        );
      },
    ),
  );
}

/// The app is already open elsewhere in this browser.
class _OtherTab extends StatelessWidget {
  const _OtherTab();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Cadence',
    debugShowCheckedModeBanner: false,
    theme: cadenceTheme(Brightness.light),
    darkTheme: cadenceTheme(Brightness.dark),
    home: const Scaffold(
      body: Center(
        child: EmptyState(
          first: 'Open in',
          second: 'another tab',
          body: 'Close the other tab, then reload this one.',
          art: 'desk',
        ),
      ),
    ),
  );
}
