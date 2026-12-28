import 'dart:io';
import 'dart:ui' as ui;

import 'package:cadence/app.dart';
import 'package:cadence/core/models.dart';
import 'package:cadence/main.dart';
import 'package:cadence/podcasts/models.dart';
import 'package:cadence/reader/curl.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'fakes.dart';
import 'fonts.dart';

/// Set to a folder to get every screen as a picture.
final _out = Platform.environment['SCREENS'];

const phone = Size(390, 844), small = Size(320, 568), mac = Size(1180, 780);

/// The app of the test that runs, and what plays its sounds.
late FakeNet net;
late Services app;
late FakeEngine engine;

Future<void> settle(WidgetTester t, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    // Pictures are decoded outside of the test's own time.
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await t.pump(const Duration(milliseconds: 120));
  }
}

Future<void> shoot(WidgetTester t, String name) async {
  expect(t.takeException(), isNull, reason: name);
  if (_out == null) return;
  final view = t.binding.renderViews.first;
  // ignore: invalid_use_of_protected_member
  final layer = view.layer! as OffsetLayer;
  await t.runAsync(() async {
    final image = await layer.toImage(
      Offset.zero & view.size * view.flutterView.devicePixelRatio,
    );
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> start(WidgetTester t, {Size size = phone}) async {
  t.view
    ..physicalSize = size * 2
    ..devicePixelRatio = 2
    ..padding = size == phone
        ? const FakeViewPadding(top: 94, bottom: 68)
        : FakeViewPadding.zero
    ..viewPadding = size == phone
        ? const FakeViewPadding(top: 94, bottom: 68)
        : FakeViewPadding.zero;
  addTearDown(t.view.reset);
  net = FakeNet();
  addAudiobookshelf(net);
  addPodcasts(net);
  engine = FakeEngine();
  app = servicesFor(net, engine: engine);
  await t.runAsync(() async {
    if (covers.isEmpty) {
      await loadFonts();
      await drawCovers();
      await CurlShader.load();
    }
    await app.load();
    await app.library.signIn(
      ServerKind.audiobookshelf,
      'abs.example',
      'root',
      'right',
    );
    await app.library.sync();
    for (final s in await app.podcasts.directory.search('night')) {
      await app.podcasts.follow(s);
    }
    await app.podcasts.refresh();
  });
}

Future<void> visit(WidgetTester t, [Widget? home]) async {
  await t.pumpWidget(CadenceApp(app, home: home));
  await settle(t);
}

Future<void> end(WidgetTester t) async {
  await t.runAsync(app.player.close);
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 5));
}

List<Episode> get fresh => app.podcasts.fresh;

Book bookOf(String id) => app.library.books.firstWhere((b) => b.remote == id);

void quietSystem() => setUp(() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
});
