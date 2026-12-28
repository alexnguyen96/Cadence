import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import '../data/opened.dart';
import '../data/settings.dart';
import 'book_page.dart';
import 'book_views.dart';
import 'covers.dart';
import 'eink.dart';
import 'servers.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// Lets someone pick book files from the device.
Future<void> addFiles(BuildContext context) async {
  final lib = App.of(context).library;
  final List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub', 'pdf', 'cbz', 'kepub'],
    );
  } catch (e) {
    if (context.mounted) say(context, 'The files cannot be opened here.');
    return;
  }
  var n = 0;
  for (final f in files) {
    try {
      await addFile(lib, f.name, await f.readAsBytes());
      n++;
    } on FormatException catch (e) {
      if (context.mounted) say(context, e.message);
    }
  }
  if (n > 0 && context.mounted) say(context, '${plural(n, 'book')} added');
}

/// The books, or the audiobooks: every way they are grouped, then the first of
/// all of them.
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, this.audio = false});
  final bool audio;

  /// How many of all are here. The rest is on a page of its own.
  static const top = 10;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library, s = app.settings;
    return WhileSeen(
      listenable: Listenable.merge([lib, s, app.downloads]),
      builder: (context) {
        final lens = Lens(audio: audio, origin: _origin(lib, s));
        final books = lib.shelved(lib.sections.all(lens));
        return LargePage(
          title: audio ? 'Audiobooks' : 'Books',
          back: false,
          onRefresh: app.refresh,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ServerSign(),
              MoreButton(round: true, items: () => _menu(context, s)),
            ],
          ),
          slivers: [
            SliverList.list(
              children: [
                _Origins(audio: audio, now: lens.origin),
                if (books.isNotEmpty) ...[
                  _Tiles(_tiles(app, lens), lens),
                  _Shelves(lens),
                  for (final x in s.arranged(_page, _rows))
                    SectionRow(x, lens, page: _page),
                  SectionTitle(
                    AllBooks.title(lens),
                    trailing: Tap(
                      minSize: 34,
                      onTap: () => push(context, AllBooks(lens)),
                      child: Text(
                        'Show All',
                        style: context.label.copyWith(fontSize: 15),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (books.isEmpty)
              SliverToBoxAdapter(child: _Nothing(audio: audio))
            else
              BookShelf.of(books.take(top).toList(), lens: lens, square: audio),
          ],
        );
      },
    );
  }

  List<Section> get _rows => audio ? Section.forAudio : Section.forBooks;
  String get _page => audio ? 'audio' : 'books';

  /// What was chosen, as long as it is still there.
  String _origin(Library lib, Settings s) {
    final origin = s.origin(audio: audio);
    return lib.accounts.any((a) => a.id == origin.split('/').first)
        ? origin
        : '';
  }

  List<MenuItem> _menu(BuildContext context, Settings s) => [
    ..._layouts(s),
    MenuItem(
      'Open Files…',
      () => addFiles(context),
      icon: CupertinoIcons.folder,
      apart: true,
    ),
    MenuItem(
      'Settings',
      () => openSettings(context),
      icon: CupertinoIcons.gear,
    ),
  ];

  List<_Tile> _tiles(Services app, Lens lens) {
    final x = app.library.sections;
    return [
      for (final k in _Kind.values)
        if (k.belongs(audio: audio))
          // The two that people look for are there from the start.
          if (k.of(app, lens).length case final n
              when n > 0 || k == _Kind.want || k == _Kind.finished)
            _Tile(k.label, k.icon, n, ShelfPage._(kind: k, lens: lens)),
      for (final g in Facet.values)
        if (g != Facet.narrators || audio)
          if (x.bundles(g, lens).length case final n when n > 0)
            _Tile(g.label, iconOf(g), n, NamesPage(g, lens: lens)),
      if (!audio)
        if (app.library.highlighted.where(lens.holds).length case final n
            when n > 0)
          _Tile(
            'Highlights',
            CupertinoIcons.pencil_outline,
            n,
            const HighlightsPage(),
          ),
    ];
  }
}

List<MenuItem> _layouts(Settings s) => [
  MenuItem(
    'Grid',
    () => s.list = false,
    icon: CupertinoIcons.square_grid_2x2,
    checked: !s.list,
  ),
  MenuItem(
    'List',
    () => s.list = true,
    icon: CupertinoIcons.list_bullet,
    checked: s.list,
  ),
];

/// Every book there is, in the order that is set here. The tab shows the first
/// of them in the same one.
class AllBooks extends StatelessWidget {
  const AllBooks(this.lens, {super.key});
  final Lens lens;

  static String title(Lens lens) =>
      lens.audio ?? false ? 'All Audiobooks' : 'All Books';

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library, s = app.settings;
    return WhileSeen(
      listenable: Listenable.merge([lib, s, app.downloads]),
      builder: (context) {
        final all = lib.sections.all(lens);
        return LargePage(
          title: title(lens),
          trailing: Builder(
            builder: (context) => Tap(
              label: 'Order',
              minSize: 44,
              onTap: () => showMenuAt(context, _orders(s)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.sort.label,
                    style: context.label.copyWith(fontSize: 15),
                  ),
                  const SizedBox(width: 5),
                  Icon(
                    CupertinoIcons.arrow_up_arrow_down,
                    size: 15,
                    color: context.colors.ink,
                  ),
                ],
              ),
            ),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                child: Text(
                  lens.audio ?? false
                      ? plural(all.length, 'audiobook')
                      : plural(all.length, 'book'),
                  style: context.note,
                ),
              ),
            ),
            BookShelf.of(
              lib.shelved(all),
              lens: lens,
              square: lens.audio ?? false,
            ),
          ],
        );
      },
    );
  }

  List<MenuItem> _orders(Settings s) => [
    for (final b in BookSort.values)
      MenuItem(b.label, () => s.sort = b, checked: s.sort == b),
    MenuItem(
      'Group by Series',
      () => s.bySeries = !s.bySeries,
      icon: CupertinoIcons.square_stack_3d_up,
      checked: s.bySeries,
      apart: true,
    ),
    for (final (i, m) in _layouts(s).indexed)
      MenuItem(
        m.title,
        m.onTap,
        icon: m.icon,
        checked: m.checked,
        apart: i == 0,
      ),
  ];
}

IconData iconOf(Facet g) => switch (g) {
  Facet.series => CupertinoIcons.square_stack_3d_up,
  Facet.authors => CupertinoIcons.person,
  Facet.narrators => CupertinoIcons.mic,
  Facet.genres => CupertinoIcons.book_circle,
  Facet.tags => CupertinoIcons.tag,
};

IconData iconOfShelf(Shelf s) => switch (s.kind) {
  ShelfKind.playlist => CupertinoIcons.music_note_list,
  ShelfKind.smart => CupertinoIcons.wand_stars,
};

/// Which server's books to show, and which of its libraries.
class _Origins extends StatelessWidget {
  const _Origins({required this.audio, required this.now});
  final bool audio;
  final String now;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    final all = lib.sections.all(Lens(audio: audio));
    final accounts = [
      for (final a in lib.accounts)
        if (all.any((b) => b.account == a.id)) a,
    ];
    if (accounts.isEmpty) return const SizedBox();
    void pick(String origin) => app.settings.setOrigin(origin, audio: audio);
    // With a single server, its libraries are what there is to choose from.
    final account = accounts.length == 1
        ? accounts.single
        : accounts.where((a) => a.id == now.split('/').first).firstOrNull;
    final libraries = [
      if (account != null)
        for (final l in lib.librariesOf(account))
          if (all.any((b) => b.account == account.id && b.library == l.id)) l,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        children: [
          if (accounts.length > 1)
            Chips(
              {'': 'All', for (final a in accounts) a.id: lib.nameOf(a)},
              now.split('/').first,
              pick,
            ),
          if (libraries.length > 1) ...[
            if (accounts.length > 1) const SizedBox(height: 8),
            Chips(
              {
                accounts.length > 1 ? account!.id : '': 'All Libraries',
                for (final l in libraries) '${account!.id}/${l.id}': l.name,
              },
              now,
              pick,
            ),
          ],
        ],
      ),
    );
  }
}

class _Tile {
  const _Tile(this.name, this.icon, this.count, this.page);
  final String name;
  final IconData icon;
  final int count;
  final Widget page;
}

class _Tiles extends StatelessWidget {
  const _Tiles(this.tiles, this.lens);
  final List<_Tile> tiles;
  final Lens lens;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(
        builder: (context, box) {
          final n = (box.maxWidth / 200).floor().clamp(2, 6);
          final width = ((box.maxWidth - 10 * (n - 1)) / n).floorToDouble();
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final t in tiles)
                Tap(
                  onTap: () => push(context, t.page),
                  child: Container(
                    width: width,
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: c.fill,
                      border: c.edge,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(t.icon, size: 19, color: c.ink),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            t.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.small.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Text(thousands(t.count), style: context.note),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The servers' smart scopes and playlists, each kind in a row.
class _Shelves extends StatelessWidget {
  const _Shelves(this.lens);
  final Lens lens;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final account = lens.origin.split('/').first;
    List<BookStack> of(ShelfKind kind) => [
      for (final s in lib.shelves)
        if (s.kind == kind && (account.isEmpty || s.account == account))
          if (lib.on(s).where(lens.holds).toList() case final books
              when books.isNotEmpty)
            (
              name: s.name,
              books: books,
              open: () => push(context, ShelfPage.of(s)),
            ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (kind, title) in const [
          (ShelfKind.smart, 'Smart Scopes'),
          (ShelfKind.playlist, 'Playlists'),
        ])
          if (of(kind) case final shelves when shelves.isNotEmpty) ...[
            SectionTitle(title),
            StackStrip(shelves),
          ],
      ],
    );
  }
}

/// One of the rows of a home page, or nothing when it would be empty.
class SectionRow extends StatelessWidget {
  const SectionRow(
    this.section,
    this.lens, {
    super.key,
    required this.page,
    this.but,
    this.above = 28,
  });
  final Section section;
  final Lens lens;
  final String page;

  /// A book the page shows elsewhere already.
  final Book? but;

  /// The room over its title.
  final double above;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), all = app.library.sections;
    if (app.settings.hiddenRows.contains('$page:${section.name}')) {
      return const SizedBox();
    }
    final Widget row;
    final Widget more;
    if (section.by case final by?) {
      final bundles = all.row(section, lens);
      if (bundles.isEmpty) return const SizedBox();
      more = NamesPage(by, lens: lens);
      final flat = AuthorCard.isFlat(bundles.expand((b) => b.books));
      row = by == Facet.authors
          ? CardStrip(
              height: AuthorCard.height(flat),
              count: bundles.length,
              card: (context, i) => AuthorCard(
                bundles[i].name,
                bundles[i].books,
                flat: flat,
                onTap: () => push(
                  context,
                  ShelfPage.of1(by, bundles[i].name, lens: lens),
                ),
              ),
            )
          : StackStrip([
              for (final b in bundles)
                (
                  name: b.name,
                  books: b.books,
                  open: () =>
                      push(context, ShelfPage.of1(by, b.name, lens: lens)),
                ),
            ]);
    } else if (section == Section.quotes) {
      final quotes = all.quotes(lens);
      if (quotes.isEmpty) return const SizedBox();
      more = const HighlightsPage();
      row = CardStrip(
        height: TopCard.height(context, TopCard.flat),
        count: quotes.length,
        card: (_, i) => QuoteCard(quotes[i].$1, quotes[i].$2),
      );
    } else {
      final books = [
        for (final b in all.books(section, lens).take(30))
          if (b.id != but?.id) b,
      ];
      if (books.isEmpty) return const SizedBox();
      more = ShelfPage._(section: section, lens: lens);
      row = switch (section) {
        Section.reading || Section.listening => CardStrip(
          height: ContinueCard.height,
          count: books.length,
          card: (_, i) => ContinueCard(books[i]),
        ),
        Section.next => _next(context, books),
        _ => BookStrip(books),
      };
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          section.label,
          top: above,
          onTap: () => push(context, more),
        ),
        row,
      ],
    );
  }

  Widget _next(BuildContext context, List<Book> books) {
    final series = {
      for (final g in App.of(
        context,
      ).library.sections.bundles(Facet.series, lens))
        g.name: g.books,
    };
    // Audiobooks alone are square, and leave the cards lower.
    final art = books.every((b) => !b.readable) ? TopCard.flat : TopCard.tall;
    return CardStrip(
      height: TopCard.height(context, art),
      count: books.length,
      card: (_, i) => NextCard(
        books[i],
        series[books[i].series] ?? [books[i]],
        lens: lens,
        art: art,
      ),
    );
  }
}

typedef BookStack = ({String name, List<Book> books, VoidCallback open});

/// Series, authors or smart scopes as small stacks of their covers.
class StackStrip extends StatelessWidget {
  const StackStrip(this.stacks, {super.key});
  final List<BookStack> stacks;

  static const _width = 128.0;
  static bool _square(Book b) => b.audio && !b.readable;

  /// Square covers alone are lower, and need no room above them.
  bool get _flat => stacks.every((s) => s.books.take(3).every(_square));
  double get _height => _flat ? 88 : 112;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _height + 48,
    child: Sideways(
      (controller) => ListView.separated(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: stacks.length,
        separatorBuilder: (_, _) => const SizedBox(width: 20),
        itemBuilder: (context, i) {
          final s = stacks[i];
          return Tap(
            label: '${s.name}, ${plural(s.books.length, 'book')}',
            onTap: s.open,
            child: SizedBox(
              width: _width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(height: _height, child: _pile(context, s.books)),
                  const SizedBox(height: 8),
                  Text(
                    s.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(plural(s.books.length, 'book'), style: context.note),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );

  Widget _pile(BuildContext context, List<Book> books) {
    final lib = App.of(context).library, top = books.take(3).toList();
    return Stack(
      children: [
        for (var i = top.length - 1; i >= 0; i--)
          Positioned(
            left: i * (_flat ? 28 : 23),
            top: i * 8.0,
            bottom: i * 8.0,
            width: (_height - i * 16) * (_flat ? 1 : 2 / 3),
            child: Align(
              alignment: Alignment.bottomLeft,
              child: CoverView(
                lib.cover(top[i]),
                title: top[i].title,
                square: _square(top[i]),
                radius: 3,
              ),
            ),
          ),
      ],
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing({required this.audio});
  final bool audio;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    if (lib.syncing.isNotEmpty) {
      return const Padding(padding: EdgeInsets.all(60), child: Spinner());
    }
    if (lib.hasServer) {
      return Empty(
        audio ? 'No audiobooks yet' : 'No books yet',
        '${lib.length > 0 && !audio ? 'What you can hear is under Audiobooks. ' : ''}'
        'What you add to your server shows up here. '
        '${onDesk ? 'Press the arrow above' : 'Pull down'} to look again.',
        icon: audio ? CupertinoIcons.headphones : CupertinoIcons.book,
      );
    }
    return Column(
      children: [
        Empty(
          audio ? 'Your audiobooks' : 'Your books',
          'Connect Audiobookshelf or BookOrbit to see your library here.',
          icon: audio ? CupertinoIcons.headphones : CupertinoIcons.book,
          action: 'Connect a Server',
          onAction: () => openSignIn(context),
        ),
        if (!audio)
          PillButton(
            'Open Files…',
            quiet: true,
            onTap: () => addFiles(context),
          ),
      ],
    );
  }
}

/// Books as covers or as a list, whichever is set.
class BookShelf extends StatelessWidget {
  BookShelf(List<Book> books, {super.key, this.square = false})
    : items = [
        for (final b in books) (name: b.title, books: [b]),
      ],
      lens = const Lens();

  /// With a series as one, where [items] has several books together.
  const BookShelf.of(
    this.items, {
    super.key,
    required this.lens,
    this.square = false,
  });
  final List<Bundle> items;
  final Lens lens;
  final bool square;

  static Key _key(Bundle g) =>
      ValueKey(g.books.length > 1 ? 'series:${g.name}' : g.books.single.id);

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    if (s.list) {
      return SliverList.separated(
        itemCount: items.length,
        separatorBuilder: (context, _) => Container(
          margin: const EdgeInsets.only(left: 88),
          height: .5,
          color: context.colors.hair,
        ),
        itemBuilder: (_, i) => items[i].books.length > 1
            ? BundleRow(items[i], Facet.series, lens: lens, key: _key(items[i]))
            : BookRow(items[i].books.single, key: _key(items[i])),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      sliver: SliverLayoutBuilder(
        builder: (context, box) {
          final w = box.crossAxisExtent;
          final n = w < 560 ? 2 : (w / 190).floor();
          final gap = w < 560 ? 28.0 : 32.0;
          final tile = (w - gap * (n - 1)) / n;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: n,
              crossAxisSpacing: gap,
              mainAxisSpacing: 16,
              mainAxisExtent:
                  tile * (square ? 1 : 1.5) + BookTile.names(context),
            ),
            itemCount: items.length,
            itemBuilder: (_, i) => items[i].books.length > 1
                ? SeriesTile(
                    items[i],
                    lens: lens,
                    square: square,
                    key: _key(items[i]),
                  )
                : BookTile(
                    items[i].books.single,
                    square: square,
                    key: _key(items[i]),
                  ),
          );
        },
      ),
    );
  }
}

enum _Kind {
  want('Want to Read', CupertinoIcons.arrow_right_circle),
  finished('Finished', CupertinoIcons.checkmark_circle),
  onHold('On Hold', CupertinoIcons.pause_circle),
  skimmed('Skimmed', CupertinoIcons.forward),
  abandoned('Did Not Finish', CupertinoIcons.xmark_circle),
  pdf('PDFs', CupertinoIcons.doc),
  comics('Comics', CupertinoIcons.photo),
  both('With Audio', CupertinoIcons.headphones),
  text('With Book', CupertinoIcons.book),
  downloaded('Downloaded', CupertinoIcons.cloud_download);

  const _Kind(this.label, this.icon);
  final String label;
  final IconData icon;

  bool belongs({required bool audio}) => switch (this) {
    pdf || comics || both => !audio,
    text => audio,
    _ => true,
  };

  List<Book> of(Services app, Lens lens) {
    final lib = app.library;
    List<Book> where(bool Function(Book) test) =>
        lib.sections.all(lens).where(test).toList();
    List<Book> status(ReadStatus s) =>
        lib.withStatus(s).where(lens.holds).toList();
    return switch (this) {
      want => status(ReadStatus.want),
      finished => status(ReadStatus.read),
      onHold => status(ReadStatus.onHold),
      skimmed => status(ReadStatus.skimmed),
      abandoned => status(ReadStatus.abandoned),
      pdf => where((b) => b.format == 'pdf'),
      comics => where((b) => b.kindLabel == 'Comic'),
      both || text => where((b) => b.audio && b.readable),
      downloaded => where(
        (b) =>
            app.downloads.has('text:${b.id}') ||
            app.downloads.has('audio:${b.id}'),
      ),
    };
  }

  /// These come with an order of their own.
  bool get ordered => index <= abandoned.index;
}

/// One playlist, series, author, kind or row.
class ShelfPage extends StatelessWidget {
  const ShelfPage._({
    this._shelf,
    this._kind,
    this._section,
    this._by,
    this._name,
    this._lens = const Lens(),
  });
  factory ShelfPage.of(Shelf s) => ShelfPage._(shelf: s.id);

  /// One [name] of a [by], such as an author.
  factory ShelfPage.of1(Facet by, String name, {Lens lens = const Lens()}) =>
      ShelfPage._(by: by, name: name, lens: lens);
  static const want = ShelfPage._(kind: _Kind.want);
  final String? _shelf;
  final _Kind? _kind;
  final Section? _section;
  final Facet? _by;
  final String? _name;
  final Lens _lens;

  List<Book> _books(Services app, Shelf? shelf) {
    final lib = app.library;
    if (shelf != null) return lib.on(shelf);
    if (_section case final s?) return lib.sections.books(s, _lens);
    if (_by case final by?) {
      final books = [
        for (final g in lib.sections.bundles(by, _lens))
          if (g.name == _name) ...g.books,
      ];
      return by == Facet.series ? books : lib.sorted(books);
    }
    final books = _kind?.of(app, _lens) ?? const <Book>[];
    return _kind?.ordered ?? true ? books : lib.sorted(books);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return WhileSeen(
      listenable: Listenable.merge([lib, app.settings, app.downloads]),
      builder: (context) {
        final shelf = lib.shelves.where((s) => s.id == _shelf).firstOrNull;
        final books = _books(app, shelf);
        return LargePage(
          title: shelf?.name ?? _name ?? _kind?.label ?? _section?.label ?? '',
          slivers: [
            if (shelf?.account case final id?)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    '${switch (shelf!.kind) {
                      ShelfKind.playlist => 'Playlist',
                      ShelfKind.smart => 'Smart scope',
                    }} on ${lib.nameOf(lib.accounts.firstWhere((a) => a.id == id))}',
                    style: context.note,
                  ),
                ),
              ),
            if (books.isEmpty)
              SliverToBoxAdapter(
                child: Empty(
                  'Nothing here yet',
                  _kind == _Kind.want
                      ? 'Add what you want to read or hear next from the '
                            'menu of any book.'
                      : _kind == _Kind.finished
                      ? 'What you finish is kept here.'
                      : 'Books appear here as soon as there are any.',
                ),
              )
            else ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              BookShelf(books, square: books.every((b) => !b.readable)),
            ],
          ],
        );
      },
    );
  }
}

/// Every series, author, narrator, genre or tag.
class NamesPage extends StatefulWidget {
  const NamesPage(this.by, {super.key, this.lens = const Lens()});
  final Facet by;
  final Lens lens;
  @override
  State<NamesPage> createState() => _NamesPageState();
}

class _NamesPageState extends State<NamesPage> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    return WhileSeen(
      listenable: lib,
      builder: (context) {
        final all = lib.sections.bundles(widget.by, widget.lens);
        final words = _words.text.trim();
        final shown = words.isEmpty
            ? all
            : [
                for (final g in all)
                  if (matches(words, g.name)) g,
              ];
        return LargePage(
          title: widget.by.label,
          slivers: [
            if (all.length > 20)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: SearchField(
                    _words,
                    widget.by.label,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
            SliverList.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) =>
                  BundleRow(shown[i], widget.by, lens: widget.lens),
            ),
          ],
        );
      },
    );
  }
}

/// A series, an author and so on as a line of a list.
class BundleRow extends StatelessWidget {
  const BundleRow(this.bundle, this.by, {super.key, required this.lens});
  final Bundle bundle;
  final Facet by;
  final Lens lens;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final (:name, :books) = bundle;
    final done = books.where((b) => lib.place(b.id)?.finished ?? false).length;
    final first = by == Facet.series
        ? SeriesTile.topOf(context, books).$1
        : books.first;
    return Tap(
      onTap: () => push(context, ShelfPage.of1(by, name, lens: lens)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: 74,
              child: CoverView(
                lib.cover(first),
                title: first.title,
                square: first.audio && !first.readable,
                radius: 3,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: context.strong.copyWith(fontSize: 16)),
                  Text(
                    [
                      plural(books.length, 'book'),
                      if (done > 0) '$done finished',
                    ].join(', '),
                    style: context.note,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: context.colors.dim,
            ),
          ],
        ),
      ),
    );
  }
}

/// Everything that was marked, book by book.
class HighlightsPage extends StatefulWidget {
  const HighlightsPage({super.key});
  @override
  State<HighlightsPage> createState() => _HighlightsPageState();
}

class _HighlightsPageState extends State<HighlightsPage> {
  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    return WhileSeen(
      listenable: lib,
      builder: (context) => LargePage(
        title: 'Highlights',
        slivers: [
          for (final b in lib.highlighted) ...[
            SliverToBoxAdapter(
              child: SectionTitle(
                b.title,
                onTap: () => push(context, BookPage(b)),
              ),
            ),
            SliverList.list(
              children: [
                for (final m in lib.marks(b.id))
                  if (m.isHighlight) HighlightRow(b, m),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
