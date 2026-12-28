import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../player/player.dart';
import 'home.dart';
import 'player.dart';
import 'player_sheets.dart';
import 'search_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// What single keys do, wherever a keyboard is.
class Keys {
  Keys._();

  /// How many screens are open that use the keys themselves, such as books.
  static int away = 0;

  static final _list = <(String, String)>[
    ('Space', 'Play or pause'),
    ('← →', 'Skip back or forward'),
    ('⇧ ← →', 'Chapter before or after'),
    ('⇧ ↑ ↓', 'Louder or quieter'),
    ('M', 'Sound off or on'),
    ('[ ]', 'Slower or faster'),
    ('B', 'Bookmark in an audiobook'),
    ('N', 'Up next and chapters'),
    ('P', 'Open the player'),
    ('/', 'Search'),
    ('1 to 5', 'Home to Search'),
    ('R', 'Look for what is new'),
    ('Esc', 'Go back'),
    ('?', 'This list'),
  ];

  static bool get _typing {
    final at = FocusManager.instance.primaryFocus?.context;
    return at != null &&
        (at.widget is EditableText ||
            at.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  static bool onKey(KeyEvent e, Services app) {
    if (e is KeyUpEvent || away > 0 || _typing) return false;
    final board = HardwareKeyboard.instance, k = e.logicalKey;
    final command = board.isMetaPressed || board.isControlPressed;
    final again = e is KeyRepeatEvent;
    if (board.isAltPressed) return false;
    final context = Home.context;
    if (context == null) return false;
    // Sheets and menus take Escape for themselves, and hide the pages.
    final over = Navigator.of(context, rootNavigator: true).canPop();

    if (command) {
      if (over || again) return false;
      if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.keyK) {
        return _do(_search);
      }
      if (k == LogicalKeyboardKey.comma) {
        return _do(() => openSettings(context));
      }
      return false;
    }

    final p = app.player, shift = board.isShiftPressed;
    if (p.isOpen) {
      // Where these two lie depends on the keyboard.
      if (e.character == '[') return _do(() => _faster(p, -.1));
      if (e.character == ']') return _do(() => _faster(p, .1));
      switch (k) {
        // A button that has the focus is pressed by it.
        case LogicalKeyboardKey.space
            when !again && FocusManager.instance.primaryFocus is FocusScopeNode:
          return _do(p.toggle);
        case LogicalKeyboardKey.arrowLeft:
          return _do(
            shift ? p.previousChapter : () => p.skip(-p.settings.back),
          );
        case LogicalKeyboardKey.arrowRight:
          return _do(shift ? p.nextChapter : () => p.skip(p.settings.forward));
        case LogicalKeyboardKey.arrowUp when shift:
          return _do(() => _louder(p, .1));
        case LogicalKeyboardKey.arrowDown when shift:
          return _do(() => _louder(p, -.1));
        case LogicalKeyboardKey.keyM when !again:
          return _do(p.mute);
        case LogicalKeyboardKey.keyB when !again && !over && !p.isPodcast:
          return _do(() => markHere(context, p));
        case LogicalKeyboardKey.keyN when !again && !over:
          return _do(() => openContents(context, p));
        case LogicalKeyboardKey.keyP when !again && !over:
          return _do(() => openPlayer(context));
      }
    }
    if (over || again) return false;
    if (e.character == '?') return _do(() => showKeys(context));
    if (e.character == '/') return _do(_search);
    const tabs = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
    ];
    if (!shift && tabs.contains(k)) {
      return _do(() => Home.show(tabs.indexOf(k)));
    }
    return switch (k) {
      LogicalKeyboardKey.escape => Home.back(),
      LogicalKeyboardKey.keyR => _do(app.refresh),
      _ => false,
    };
  }

  static bool _do(FutureOr<void> Function() what) {
    unawaited(Future.sync(what));
    return true;
  }

  static void _search() {
    Home.show(4);
    SearchPage.ask();
  }

  static void _louder(Player p, double by) =>
      p.settings.volume = (p.settings.volume + by).clamp(0, 1);

  static void _faster(Player p, double by) =>
      p.setSpeed((((p.speed + by) * 10).round() / 10).clamp(.5, 5));
}

/// The list of keys.
Future<void> showKeys(BuildContext context) => showSheet<void>(
  context,
  (context) => Column(
    children: [
      const SheetBar('Keyboard Shortcuts'),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.only(top: 6, bottom: 24),
          children: [
            Group(
              children: [
                for (final (key, what) in Keys._list)
                  GroupRow(
                    what,
                    trailing: Text(
                      key,
                      style: context.small.copyWith(color: context.colors.dim),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    ],
  ),
);
