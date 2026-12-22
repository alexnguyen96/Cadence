import 'package:flutter/material.dart';

import 'data/storage.dart';
import 'services/services.dart';
import 'ui/app_scope.dart';
import 'ui/kit.dart';
import 'ui/onboarding.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
      // Nothing typed may be lost if iOS ends the app in the background.
      onHide: () => widget.services.store.isLoaded
          ? widget.services.store.saveNow()
          : null,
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
        return MaterialApp(
          title: 'Cadence',
          debugShowCheckedModeBanner: false,
          themeMode: switch (store.setting<String>('theme')) {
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
          themeAnimationDuration: Motion.state,
          builder: (context, child) => DismissKeyboard(child: child!),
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
