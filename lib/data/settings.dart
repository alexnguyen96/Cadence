import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../podcasts/choices.dart';
import 'storage.dart';

/// How the player is painted. Each look uses one ink on one ground.
enum PlayerLook {
  match('Match Appearance', 'White by day, black in dark mode'),
  white('White', 'Black on white, always'),
  black('Black', 'White on black, always'),
  cover('Cover Colour', "The cover's main colour, flat"),
  blurred('Blurred Cover', 'As in Apple Books');

  const PlayerLook(this.label, this.about);
  final String label;
  final String about;

  /// E-ink shows no colours.
  PlayerLook get onPaper => this == black ? black : white;
}

enum PageTurn {
  curl('Curl'),
  slide('Slide'),
  none('None'),
  scroll('Scroll');

  const PageTurn(this.label);
  final String label;
}

/// What a headphone's buttons for the next and the previous track do.
enum Press {
  skip('Skip'),
  chapter('Chapter'),
  episode('Next Episode'),
  bookmark('Bookmark in Books'),
  none('Nothing');

  const Press(this.label);
  final String label;
}

enum ReaderTheme { white, sepia, gray, black }

enum BookSort {
  recent('Recent'),
  title('Title'),
  author('Author'),
  added('Date Added'),
  series('Series');

  const BookSort(this.label);
  final String label;
}

/// What the user chose, kept as one document.
class Settings extends ChangeNotifier {
  Settings(this._storage);
  final Storage _storage;
  Json _values = {};

  Future<void> load() async {
    final text = await _storage.read('settings');
    if (text != null) _values = jsonDecode(text) as Json;
    notifyListeners();
  }

  void _set(String key, Object? value) {
    if (_values[key] == value) return;
    value == null ? _values.remove(key) : _values[key] = value;
    unawaited(_storage.write('settings', jsonEncode(_values)));
    notifyListeners();
  }

  T _get<T>(String key, T otherwise) {
    final v = _values[key];
    return v is T ? v : otherwise;
  }

  double _number(String key, double otherwise) =>
      (_values[key] as num?)?.toDouble() ?? otherwise;

  T _name<T extends Enum>(String key, List<T> all, T otherwise) =>
      all.where((e) => e.name == _values[key]).firstOrNull ?? otherwise;

  /// This installation, so that servers can tell its sessions apart.
  String device(String Function() make) {
    if (_values['device'] == null) _set('device', make());
    return _values['device'] as String;
  }

  // Appearance
  ThemeMode get theme => _name('theme', ThemeMode.values, ThemeMode.system);
  set theme(ThemeMode v) => _set('theme', v.name);

  /// For e-ink screens: plain white and nothing that moves.
  bool get paper => _get('paper', paperAtFirst);
  set paper(bool v) => _set('paper', v);

  /// Cadence on Android is made for e-ink. Other screens can switch it off.
  static bool paperAtFirst =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// The volume buttons turn pages while nothing plays. Only Android asks.
  bool get volumeKeys => _get('volumeKeys', paperAtFirst);
  set volumeKeys(bool v) => _set('volumeKeys', v);

  /// Clears an e-ink screen after so many pages; 0 leaves that to the device.
  int get flash => _get('flash', 0);
  set flash(int v) => _set('flash', v);

  // Library
  BookSort get sort => _name('sort', BookSort.values, BookSort.recent);
  set sort(BookSort v) => _set('sort', v.name);

  /// The books of a series are one on the shelf.
  bool get bySeries => _get('bySeries', true);
  set bySeries(bool v) => _set('bySeries', v);
  bool get list => _get('list', false);
  set list(bool v) => _set('list', v);

  /// The server or library whose books a tab shows; empty for all.
  String origin({required bool audio}) =>
      _get(audio ? 'audioOrigin' : 'bookOrigin', '');
  void setOrigin(String v, {required bool audio}) =>
      _set(audio ? 'audioOrigin' : 'bookOrigin', v.isEmpty ? null : v);

  /// Rows that someone does not want to see, as `page:row`.
  Set<String> get hiddenRows =>
      _get<List>('hiddenRows', const []).cast<String>().toSet();
  void hideRow(String row, bool hidden) {
    final next = {...hiddenRows};
    hidden ? next.add(row) : next.remove(row);
    _set('hiddenRows', next.isEmpty ? null : next.toList());
  }

  /// The rows of a page in someone's own order. One that is new since then
  /// comes after the one it follows from the start.
  List<T> arranged<T extends Enum>(String page, List<T> all) {
    final names = _get<List>('rows:$page', const []);
    if (names.isEmpty) return all;
    final out = [for (final n in names) ?all.asNameMap()[n]];
    for (final (i, row) in all.indexed) {
      if (!out.contains(row)) {
        out.insert(i == 0 ? 0 : out.indexOf(all[i - 1]) + 1, row);
      }
    }
    return out;
  }

  void arrange(String page, List<Enum> rows) =>
      _set('rows:$page', [for (final r in rows) r.name]);

  /// Whether the tabs have their names below the icons.
  bool get tabNames => _get('tabNames', true);
  set tabNames(bool v) => _set('tabNames', v);

  // Player
  PlayerLook get look => _name('look', PlayerLook.values, PlayerLook.match);
  set look(PlayerLook v) => _set('look', v.name);
  int get back => _get('back', 10);
  set back(int v) {
    if (v != back) untold = [...untold, 'back'];
    _set('back', v);
  }

  int get forward => _get('forward', 30);
  set forward(int v) {
    if (v != forward) untold = [...untold, 'forward'];
    _set('forward', v);
  }

  /// Minutes the sleep timer was last set to by hand.
  int get sleepFor => _get('sleepFor', 45);
  set sleepFor(int v) => _set('sleepFor', v);

  /// The scrubber and the lock screen show the whole book, not the chapter.
  bool get whole => _get('whole', false);
  set whole(bool v) => _set('whole', v);

  /// Two and three presses on most headphones.
  Press get nextPress => _name('nextPress', Press.values, Press.skip);
  set nextPress(Press v) => _set('nextPress', v.name);
  Press get previousPress => _name('previousPress', Press.values, Press.skip);
  set previousPress(Press v) => _set('previousPress', v.name);
  double get volume => _number('volume', 1);
  set volume(double v) => _set('volume', v);

  /// Books keep theirs one by one. Shows have theirs in Podcasts.prefs.
  double bookSpeed(String book) {
    final own = (_values['speeds'] as Json?)?[book] as num?;
    return own?.toDouble() ?? usualSpeed(podcast: false);
  }

  double usualSpeed({required bool podcast}) =>
      _number(podcast ? 'podcastSpeed' : 'bookSpeed', 1);
  void setSpeed(String key, double v) =>
      _set('speeds', {...?(_values['speeds'] as Json?), key: v});
  void setUsualSpeed(double v, {required bool podcast}) =>
      _set(podcast ? 'podcastSpeed' : 'bookSpeed', v);

  // Reader
  ReaderTheme get page => _name('page', ReaderTheme.values, ReaderTheme.white);
  set page(ReaderTheme v) => _set('page', v.name);

  /// Whether dark mode has a page colour of its own, which is black until
  /// another one is chosen there.
  bool get pageFollows => _get('pageFollows', true);
  set pageFollows(bool v) => _set('pageFollows', v);
  ReaderTheme get _pageAtNight => _name(
    'pageAtNight',
    ReaderTheme.values,
    page == ReaderTheme.gray ? ReaderTheme.gray : ReaderTheme.black,
  );

  ReaderTheme pageIn({required bool dark}) =>
      dark && pageFollows ? _pageAtNight : page;
  void choosePage(ReaderTheme v, {required bool dark}) =>
      dark && pageFollows ? _set('pageAtNight', v.name) : page = v;
  PageTurn get turn => _name('turn', PageTurn.values, PageTurn.curl);
  set turn(PageTurn v) => _set('turn', v.name);

  /// Empty for the book's own font.
  String get font => _get('font', '');
  set font(String v) => _set('font', v);
  double get textSize => _number('textSize', 19);
  set textSize(double v) => _set('textSize', v);
  double get lineHeight => _number('lineHeight', 1.4);
  set lineHeight(double v) => _set('lineHeight', v);
  double get margin => _number('margin', 28);
  set margin(double v) => _set('margin', v);
  bool get justify => _get('justify', true);
  set justify(bool v) => _set('justify', v);
  bool get bold => _get('bold', false);
  set bold(bool v) => _set('bold', v);

  /// Tapping either edge goes forward.
  bool get bothForward => _get('bothForward', false);
  set bothForward(bool v) => _set('bothForward', v);

  // Podcasts

  /// What happens when an ad, a sponsor and so on comes up.
  Passing passing(Piece p) => _name(
    'part-${p.name}',
    Passing.values,
    // There used to be a switch for each of three.
    switch (p) {
          Piece.ad => _get('skipAds', true),
          Piece.sponsor => _get('skipSponsors', true),
          Piece.promo => _get('skipPromos', true),
          _ => false,
        }
        ? Passing.skip
        : Passing.play,
  );
  void pass(Piece p, Passing v) => _set('part-${p.name}', v.name);

  bool get findsAds => passing(Piece.ad) != Passing.play;
  bool get findsSponsors =>
      Piece.values.any((p) => p != Piece.ad && passing(p) != Passing.play);

  /// Shorter ones are left alone.
  int get shortest => _get('shortest', 0);
  set shortest(int v) => _set('shortest', v);
  bool get secondCopy => _get('secondCopy', true);
  set secondCopy(bool v) => _set('secondCopy', v);

  /// A tap in Up Next plays the episode instead of showing what it is about.
  bool get tapPlays => _get('tapPlays', false);
  set tapPlays(bool v) => _set('tapPlays', v);

  /// With all of Up Next picked, nothing can take it away.
  bool get guardsLine => _get('guardsLine', true);
  set guardsLine(bool v) => _set('guardsLine', v);

  /// Any of Up Next follows; their order stays as it is.
  bool get shuffles => _get('shuffles', false);
  set shuffles(bool v) => _set('shuffles', v);

  /// How many of Up Next are kept offline.
  int get keepUpNext => _get('keepUpNext', 0);
  set keepUpNext(int v) => _set('keepUpNext', v);

  /// Automatic downloads wait for a network that costs nothing.
  bool get wifiOnly => _get('wifiOnly', true);
  set wifiOnly(bool v) => _set('wifiOnly', v);

  AfterPlayed get afterPlayed =>
      _name('afterPlayed', AfterPlayed.values, AfterPlayed.atOnce);
  set afterPlayed(AfterPlayed v) => _set('afterPlayed', v.name);
  Inactive get inactive => _name('inactive', Inactive.values, Inactive.never);
  set inactive(Inactive v) => _set('inactive', v.name);
  bool get archiveStarred => _get('archiveStarred', false);
  set archiveStarred(bool v) => _set('archiveStarred', v);

  Trim get trim => _name('trim', Trim.values, Trim.off);
  set trim(Trim v) => _set('trim', v.name);
  bool get boost => _get('boost', false);
  set boost(bool v) => _set('boost', v);

  /// Goes back a little after a long pause.
  bool get rewinds => _get('rewinds', true);
  set rewinds(bool v) => _set('rewinds', v);

  /// Goes on with the list an episode came from once Up Next is empty.
  bool get autoplay => _get('autoplay', true);
  set autoplay(bool v) => _set('autoplay', v);

  ShowOrder get showOrder =>
      _name('showOrder', ShowOrder.values, ShowOrder.title);
  set showOrder(ShowOrder v) {
    if (v != showOrder) untold = [...untold, 'order'];
    _set('showOrder', v.name);
  }

  Badges get badges => _name('badges', Badges.values, Badges.unplayed);
  set badges(Badges v) => _set('badges', v.name);
  bool get showList => _get('showList', false);
  set showList(bool v) => _set('showList', v);

  /// Tells of new episodes of the shows that have it switched on.
  bool get notify => _get('notify', false);
  set notify(bool v) => _set('notify', v);

  /// The last words searched for, newest first.
  List<String> get searches => _get<List>('searches', const []).cast<String>();
  void searched(String words) {
    if (words.length < 2) return;
    _set(
      'searches',
      [
        words,
        for (final s in searches)
          if (s.toLowerCase() != words.toLowerCase()) s,
      ].take(8).toList(),
    );
  }

  void forgetSearches() => _set('searches', null);

  /// Empty for the device's own country.
  String get region => _get('region', '');
  set region(String v) => _set('region', v);

  /// Takes over what was chosen on another device.
  void heard({int? back, int? forward, ShowOrder? order}) {
    if (back != null && back > 0) _set('back', back);
    if (forward != null && forward > 0) _set('forward', forward);
    if (order != null) _set('showOrder', order.name);
  }

  /// What Pocket Casts has not heard yet: `back`, `forward` and `order`.
  List<String> get untold => _get<List>('untold', const []).cast<String>();
  set untold(List<String> v) => _set('untold', v.isEmpty ? null : v);
}
