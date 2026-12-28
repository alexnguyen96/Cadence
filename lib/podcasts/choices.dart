import '../core/models.dart';

/// The order of a show's episodes, numbered as Pocket Casts does.
enum EpisodeOrder {
  titleUp('Title, A to Z'),
  titleDown('Title, Z to A'),
  oldest('Oldest First'),
  newest('Newest First'),
  shortest('Shortest First'),
  longest('Longest First'),
  serial('Season and Number');

  const EpisodeOrder(this.label);
  final String label;

  /// What can be chosen here. Pocket Casts has more, and they are kept.
  static const shown = [newest, oldest, titleUp, titleDown];
}

enum Grouping {
  none('None'),
  downloaded('Downloaded'),
  unplayed('Unplayed'),
  season('Season'),
  starred('Starred');

  const Grouping(this.label);
  final String label;
}

enum Trim {
  off('Off'),
  mild('Mild'),
  medium('Medium'),
  most('Mad Max');

  const Trim(this.label);
  final String label;
}

/// When a played episode is put away.
enum AfterPlayed {
  never('Never', null),
  atOnce('After Playing', Duration.zero),
  day('After 24 Hours', Duration(days: 1)),
  twoDays('After 2 Days', Duration(days: 2)),
  week('After 1 Week', Duration(days: 7));

  const AfterPlayed(this.label, this.wait);
  final String label;
  final Duration? wait;
}

/// When an episode nobody touches is put away.
enum Inactive {
  never('Never', null),
  day('After 24 Hours', Duration(days: 1)),
  twoDays('After 2 Days', Duration(days: 2)),
  week('After 1 Week', Duration(days: 7)),
  twoWeeks('After 2 Weeks', Duration(days: 14)),
  month('After 30 Days', Duration(days: 30)),
  threeMonths('After 3 Months', Duration(days: 90));

  const Inactive(this.label, this.wait);
  final String label;
  final Duration? wait;
}

/// How shows are sorted, numbered as Pocket Casts' server does.
enum ShowOrder {
  added('Date Followed'),
  title('Title'),
  latest('Latest Episode'),
  custom('My Own'),
  played('Recently Played');

  const ShowOrder(this.label);
  final String label;
}

enum Badges {
  off('Off'),
  latest('Only Latest Episode'),
  unplayed('All Unplayed');

  const Badges(this.label);
  final String label;
}

T pick<T>(List<T> all, int i, T otherwise) =>
    i >= 0 && i < all.length ? all[i] : otherwise;

/// One thing that can be chosen for a show. [field] is its number among the
/// settings that Pocket Casts keeps, 0 when it lives elsewhere.
enum Pref {
  notify(1, false),
  queue(2, false),
  queueFirst(3, 0),
  ownArchive(4, false),
  ownEffects(5, false),
  speed(6, 1.0),
  trim(7, 0),
  boost(8, false),
  first(9, 0),
  last(10, 0),
  order(11, 3),
  afterPlayed(12, 1),
  inactive(13, 0),
  limit(14, 0),
  group(15, 0),
  showArchived(16, false),
  folder(0, ''),
  position(0, 0),
  added(0, 0),
  download(0, false);

  const Pref(this.field, this.usual);
  final int field;
  final Object usual;
}

/// What the user chose for one show, and what of it the server has not heard.
class ShowPrefs {
  const ShowPrefs([this._values = const {}, this.dirty = const {}]);
  factory ShowPrefs.fromJson(Json j) => ShowPrefs(
    {
      for (final p in Pref.values)
        p: ?switch (j[p.name]) {
          final num v when p.usual is double => v.toDouble(),
          final v => v,
        },
    },
    {
      for (final e in (j['dirty'] as Json? ?? const {}).entries)
        ?Pref.values.asNameMap()[e.key]: e.value as int,
    },
  );

  final Map<Pref, Object> _values;

  /// When each was changed here, until the server knows.
  final Map<Pref, int> dirty;

  Object operator [](Pref p) => _values[p] ?? p.usual;
  bool _on(Pref p) => this[p] as bool;
  int _n(Pref p) => this[p] as int;

  bool get notify => _on(Pref.notify);
  bool get download => _on(Pref.download);
  bool get queue => _on(Pref.queue);
  bool get queueFirst => _n(Pref.queueFirst) == 1;
  int get first => _n(Pref.first);
  int get last => _n(Pref.last);
  bool get ownEffects => _on(Pref.ownEffects);
  double get speed => this[Pref.speed] as double;
  Trim get trim => pick(Trim.values, _n(Pref.trim), Trim.off);
  bool get boost => _on(Pref.boost);
  bool get ownArchive => _on(Pref.ownArchive);
  AfterPlayed get afterPlayed =>
      pick(AfterPlayed.values, _n(Pref.afterPlayed), AfterPlayed.atOnce);
  Inactive get inactive =>
      pick(Inactive.values, _n(Pref.inactive), Inactive.never);

  /// Only this many of the newest stay, 0 for all.
  int get limit => ownArchive ? _n(Pref.limit) : 0;
  EpisodeOrder get order =>
      pick(EpisodeOrder.values, _n(Pref.order), EpisodeOrder.newest);
  Grouping get group => pick(Grouping.values, _n(Pref.group), Grouping.none);
  bool get showArchived => _on(Pref.showArchived);

  /// Empty when it is in none.
  String get folder => this[Pref.folder] as String;
  int get position => _n(Pref.position);

  /// When it was followed, in milliseconds.
  int get added => _n(Pref.added);

  /// [at] is when the user changed it, null when the server did.
  ShowPrefs put(Pref p, Object v, {int? at}) =>
      ShowPrefs({..._values, p: v}, at == null ? dirty : {...dirty, p: at});

  /// Without the marks the server now knows of.
  ShowPrefs told(int upTo) => ShowPrefs(_values, {
    for (final e in dirty.entries)
      if (e.value > upTo) e.key: e.value,
  });

  Json toJson() => {
    for (final e in _values.entries)
      if (e.value != e.key.usual) e.key.name: e.value,
    if (dirty.isNotEmpty)
      'dirty': {for (final e in dirty.entries) e.key.name: e.value},
  };
}

/// Shows kept together.
class Folder {
  const Folder({
    required this.id,
    required this.name,
    this.color = 0,
    this.position = 0,
    this.order = ShowOrder.added,
    this.added = 0,
    this.gone = false,
    this.dirty = 0,
  });
  factory Folder.fromJson(Json j) => Folder(
    id: j['id'] as String,
    name: j['n'] as String,
    color: j['c'] as int? ?? 0,
    position: j['p'] as int? ?? 0,
    order: pick(ShowOrder.values, j['o'] as int? ?? 0, ShowOrder.added),
    added: j['a'] as int? ?? 0,
    gone: j['x'] as bool? ?? false,
    dirty: j['d'] as int? ?? 0,
  );
  final String id;
  final String name;

  /// One of Pocket Casts' twelve; Cadence draws folders without colour.
  final int color;
  final int position;
  final ShowOrder order;
  final int added;

  /// Deleted here, which the server has not heard yet.
  final bool gone;

  /// When it was changed here, 0 when the server knows it so.
  final int dirty;

  Folder copyWith({
    String? name,
    int? position,
    ShowOrder? order,
    bool? gone,
    int? dirty,
  }) => Folder(
    id: id,
    name: name ?? this.name,
    color: color,
    position: position ?? this.position,
    order: order ?? this.order,
    added: added,
    gone: gone ?? this.gone,
    dirty: dirty ?? this.dirty,
  );

  Json toJson() => {
    'id': id,
    'n': name,
    if (color != 0) 'c': color,
    if (position != 0) 'p': position,
    'o': order.index,
    'a': added,
    if (gone) 'x': true,
    if (dirty > 0) 'd': dirty,
  };
}

/// The parts of an episode that can be passed over. All but the first are
/// SponsorBlock's, and mean what they mean there.
enum Piece {
  ad(
    'Inserted Ads',
    'Ad',
    'an ad',
    'Spots that were cut into the recording. Only in downloaded episodes',
  ),
  sponsor('Sponsors', 'Sponsor', 'a sponsor', 'Paid reads by the hosts'),
  promo(
    'Self-Promotion',
    'Promotion',
    'a promotion',
    'Memberships, merchandise, other shows',
  ),
  reminder(
    'Reminders',
    'Reminder',
    'a reminder',
    'To subscribe, to rate, to write in',
  ),
  intro('Intros and Pauses', 'Intro', 'an intro', 'Music and nothing said'),
  outro('Endings', 'Ending', 'the ending', 'Credits and goodbyes'),
  preview(
    'Previews and Recaps',
    'Preview',
    'a preview',
    'What is to come, or was before',
  ),
  filler('Tangents', 'Tangent', 'a tangent', 'Jokes and asides');

  const Piece(this.label, this.one, this.a, this.about);
  final String label;

  /// `Ad` and `an ad`.
  final String one;
  final String a;
  final String about;

  static Piece of(String kind) =>
      kind == 'slot' ? ad : values.asNameMap()[kind] ?? sponsor;
}

/// What to do when such a part comes.
enum Passing {
  skip('Skip'),
  ask('Ask'),
  mark('Only Show'),
  play('Off');

  const Passing(this.label);
  final String label;
}
