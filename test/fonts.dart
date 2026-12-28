import 'dart:io';

import 'package:flutter/services.dart';

/// Tests draw boxes instead of letters unless the fonts are loaded.
Future<void> loadFonts() async {
  final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  for (final (family, files) in [
    ('Cadence Display', ['assets/fonts/SourceSerif4Display-Bold.ttf']),
    (
      'Source Serif',
      [
        for (final s in ['Regular', 'Italic', 'Bold', 'BoldItalic'])
          'assets/fonts/SourceSerif4-$s.ttf',
      ],
    ),
    for (final name in ['Inter', 'Roboto', 'CupertinoSystemText'])
      (
        name,
        [
          for (final s in ['Regular', 'Medium', 'SemiBold', 'Bold'])
            'assets/fonts/Inter-$s.ttf',
        ],
      ),
    (
      'MaterialIcons',
      [
        '${sdk.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
        '${sdk.path}/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ],
    ),
    (
      'packages/cupertino_icons/CupertinoIcons',
      [
        '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
            'cupertino_icons-1.0.9/assets/CupertinoIcons.ttf',
      ],
    ),
  ]) {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File(f);
      if (file.existsSync()) {
        loader.addFont(
          Future.value(ByteData.sublistView(file.readAsBytesSync())),
        );
      }
    }
    await loader.load();
  }
}
