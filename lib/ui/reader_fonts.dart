import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../reader/layout.dart' show systemFont;

/// A font that books can be set in.
class ReaderFont {
  const ReaderFont(this.name, this.family) : _files = null, _kind = '';

  /// One that comes with the app.
  const ReaderFont._bundled(this.name, this._files, [this._kind = 'ttf'])
    : family = name;

  final String name;

  /// What the system calls it. Empty for whatever the book asks for.
  final String family;
  final String? _files;
  final String _kind;

  static const _own = [
    ReaderFont._bundled('Atkinson Hyperlegible', 'AtkinsonHyperlegibleNext'),
    ReaderFont._bundled('Bitter', 'Bitter'),
    ReaderFont._bundled('EB Garamond', 'EBGaramond'),
    ReaderFont._bundled('Libre Baskerville', 'LibreBaskerville'),
    ReaderFont._bundled('Literata', 'Literata'),
    ReaderFont._bundled('Lora', 'Lora'),
    ReaderFont._bundled('OpenDyslexic', 'OpenDyslexic', 'otf'),
  ];

  /// Those every iPhone and Mac has. Apple's list also names Athelas, Iowan and
  /// Seravek, but an app that asks for them gets another font.
  static const _apple = [
    ReaderFont('Avenir Next', 'Avenir Next'),
    ReaderFont('Baskerville', 'Baskerville'),
    ReaderFont('Charter', 'Charter'),
    ReaderFont('Cochin', 'Cochin'),
    ReaderFont('Georgia', 'Georgia'),
    ReaderFont('Helvetica Neue', 'Helvetica Neue'),
    ReaderFont('Hoefler Text', 'Hoefler Text'),
    ReaderFont('Optima', 'Optima'),
    ReaderFont('Palatino', 'Palatino'),
    ReaderFont('San Francisco', systemFont),
    ReaderFont('Times New Roman', 'Times New Roman'),
    ReaderFont('Verdana', 'Verdana'),
  ];

  /// All there are on this device, the book's own first.
  static List<ReaderFont> get all {
    final apple =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS);
    return [
      const ReaderFont('Original', ''),
      ...[
        ..._own,
        const ReaderFont('Source Serif', 'Source Serif'),
        if (apple) ..._apple else const ReaderFont('Inter', 'Inter'),
      ]..sort((a, b) => a.name.compareTo(b.name)),
    ];
  }

  /// The one with this family. What was chosen on another device may not be
  /// here; books are set in Source Serif then.
  static ReaderFont of(String family) {
    final all = ReaderFont.all;
    return all.where((f) => f.family == family).firstOrNull ??
        all.firstWhere((f) => f.family == 'Source Serif');
  }

  static final _here = <String>{}, _coming = <String, Future<void>>{};

  /// Reads it, unless that was done before. The fonts of the app are not in the
  /// list that is loaded with it: a browser would fetch them all before its
  /// first page.
  Future<void> load() {
    final files = _files;
    if (files == null || _here.contains(family)) return Future.value();
    return _coming[family] ??= () async {
      final loader = FontLoader(family);
      for (final style in const ['Regular', 'Italic', 'Bold', 'BoldItalic']) {
        loader.addFont(rootBundle.load('assets/reading/$files-$style.$_kind'));
      }
      try {
        await loader.load();
        _here.add(family);
      } catch (e) {
        // Whoever asks next tries again.
        debugPrint('$name: $e');
      }
      unawaited(_coming.remove(family));
    }();
  }
}
