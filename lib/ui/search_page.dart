import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../podcasts/models.dart';
import 'book_page.dart';
import 'book_views.dart';
import 'discover_page.dart' show ShowTile;
import 'eink.dart';
import 'episodes.dart';
import 'library_page.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

/// Where to look: all books of a kind, all podcasts, or one server with
/// everything it has.
class SearchScope {
  const SearchScope.books() : audio = false, account = null, podcasts = false;
  const SearchScope.audiobooks()
    : audio = true,
      account = null,
      podcasts = false;
  const SearchScope.podcasts() : audio = null, account = null, podcasts = true;
  const SearchScope.server(Account this.account)
    : audio = null,
      podcasts = false;

  final bool? audio;
  final Account? account;

  /// Only these, from everywhere. A server may have some as well.
  final bool podcasts;

  /// Every place there is something to look for, in the order of the tabs.
  static List<SearchScope> all(Services app) {
    final lib = app.library;
    return [
      if (lib.books.any((b) => b.readable)) const SearchScope.books(),
      if (lib.books.any((b) => b.audio)) const SearchScope.audiobooks(),
      const SearchScope.podcasts(),
      for (final a in lib.accounts)
        if (a.kind != ServerKind.device) SearchScope.server(a),
    ];
  }

  String title(Services app) => switch (account) {
    final a? => app.library.nameOf(a),
    _ when podcasts => 'Podcasts',
    _ => audio! ? 'Audiobooks' : 'Books',
  };

  Lens get lens => Lens(audio: audio, origin: account?.id ?? '');

  List<Book> books(Services app) =>
      podcasts ? const [] : app.library.sections.all(lens);

  List<Show> shows(Services app) => podcasts
      ? app.podcasts.shows
      : account == null
      ? const []
      : [
          for (final s in app.podcasts.shows)
            if (s.account == account!.id) s,
        ];

  /// What the words may be looked for in.
  List<SearchBy> by(Services app) {
    final all = podcasts ? const <Book>[] : books(app);
    return [
      SearchBy.all,
      if (all.isNotEmpty) SearchBy.titles,
      for (final by in SearchBy.values)
        // Who reads aloud matters to those who listen.
        if (by.facet case final f?
            when (f != Facet.narrators || audio != false) &&
                all.any((b) => f.of(b).isNotEmpty))
          by,
      if (podcasts || shows(app).isNotEmpty) ...[
        SearchBy.shows,
        SearchBy.episodes,
      ],
      if (podcasts) SearchBy.hosts,
    ];
  }
}

/// The pills at the top of a search.
enum SearchBy {
  all('All'),
  titles('Titles'),
  authors('Authors', Facet.authors),
  narrators('Narrators', Facet.narrators),
  series('Series', Facet.series),
  genres('Genres', Facet.genres),
  tags('Tags', Facet.tags),
  shows('Podcasts'),
  episodes('Episodes'),
  hosts('Publishers');

  const SearchBy(this.label, [this.facet]);
  final String label;
  final Facet? facet;
}

/// Everything a book can be found by.
bool _found(String q, Book b) => matches(
  q,
  '${b.title} ${b.subtitle} ${b.author} ${b.narrator} ${b.series}',
);

/// Podcasts and episodes from the directory, once the typing stops.
mixin _Asks<T extends StatefulWidget> on State<T> {
  final text = TextEditingController();
  Timer? _wait;
  List<Show>? shows;
  List<Episode> episodes = const [];
  String? problem;
  String _asked = '';

  String get words => text.text.trim();

  /// Off where only what is here is looked through.
  bool get asks => true;

  @override
  void dispose() {
    _wait?.cancel();
    text.dispose();
    super.dispose();
  }

  void typed(String s) {
    setState(() {
      shows = null;
      episodes = const [];
      problem = null;
    });
    _wait?.cancel();
    if (!asks || s.trim().length < 2) return;
    _wait = Timer(const Duration(milliseconds: 500), look);
  }

  Future<void> look() async {
    _wait?.cancel();
    final q = _asked = words;
    if (!asks || q.length < 2) return;
    final pods = App.of(context).podcasts;
    try {
      final (found, theirs) = q.startsWith(RegExp('https?://'))
          ? ([await pods.fromFeed(q)], const <(Episode, Show)>[])
          : await pods.search(q);
      if (!mounted || q != _asked) return;
      for (final (e, s) in theirs) {
        pods.meet(s, e);
      }
      setState(() {
        shows = found;
        episodes = [for (final (e, _) in theirs) e];
      });
    } catch (e) {
      if (mounted && q == _asked) setState(() => problem = '$e');
    }
  }

  void note() => App.of(context).settings.searched(words);

  Widget field(String hint, {FocusNode? focus, bool autofocus = false}) =>
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
          child: SearchField(
            text,
            hint,
            focus: focus,
            autofocus: autofocus,
            onChanged: typed,
            onSubmitted: (_) {
              note();
              unawaited(look());
            },
            onClear: () {
              text.clear();
              typed('');
            },
          ),
        ),
      );

  /// While the directory is asked, or when it did not answer.
  Widget get waiting => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: problem != null
            ? Text(problem!, style: context.note, textAlign: TextAlign.center)
            : words.length < 2
            ? null
            : const Spinner(),
      ),
    ),
  );

  Widget line(String text) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Text(text, style: context.note),
    ),
  );

  Widget bookRow(Book b) => BookRow(
    b,
    key: ValueKey(b.id),
    onTap: () {
      note();
      unawaited(push(context, BookPage(b)));
    },
  );
}

/// The tab: every place to look in as a section of its own. Books are found at
/// once; podcasts from the directory once the typing stops.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  static final _focus = FocusNode();

  /// Puts the cursor where one types, once the page is there.
  static void ask() => WidgetsBinding.instance.addPostFrameCallback(
    (_) => _focus.requestFocus(),
  );

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> with _Asks {
  /// How many of each section are here. The rest is behind its title.
  static const _top = 3;

  void _open(SearchScope scope) {
    if (words.isNotEmpty) note();
    unawaited(push(context, ScopePage(scope, words: words)));
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), settings = app.settings;
    return ListenableBuilder(
      listenable: Listenable.merge([
        app.library,
        app.podcasts,
        app.downloads,
        settings,
      ]),
      builder: (context, _) {
        final q = words, scopes = SearchScope.all(app);
        final parts = [
          for (final s in scopes)
            ...q.isEmpty ? _shelf(app, s) : _results(app, s, q),
        ];
        return LargePage(
          title: 'Search',
          back: false,
          slivers: [
            field('Books, Authors, Podcasts', focus: SearchPage._focus),
            if (q.isEmpty && settings.searches.isNotEmpty) ..._recent(context),
            ...parts,
          ],
        );
      },
    );
  }

  Widget _title(Services app, SearchScope s) => SliverToBoxAdapter(
    child: SectionTitle(s.title(app), top: 18, onTap: () => _open(s)),
  );

  /// Before anything is typed: what there is to look through.
  List<Widget> _shelf(Services app, SearchScope s) {
    final books = [...s.books(app)]..sort((a, b) => b.added.compareTo(a.added));
    final shows = s.shows(app);
    return [
      _title(app, s),
      if (books.isNotEmpty)
        SliverToBoxAdapter(
          child: BookStrip(books.take(20).toList(), height: 132),
        )
      else if (shows.isNotEmpty)
        SliverToBoxAdapter(
          child: SizedBox(
            height:
                112 + 8 + MediaQuery.textScalerOf(context).scale(13) / 13 * 36,
            child: Sideways(
              (controller) => ListView.separated(
                controller: controller,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: shows.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (_, i) => ShowTile(shows[i], width: 112),
              ),
            ),
          ),
        )
      else
        line(
          s.podcasts
              ? 'Find podcasts and episodes, or paste the address of a feed.'
              : 'Nothing here yet',
        ),
    ];
  }

  /// The best of what was found in one place.
  List<Widget> _results(Services app, SearchScope s, String q) {
    final books = [
      for (final b in s.books(app))
        if (_found(q, b)) b,
    ];
    final mine = [
      for (final x in s.shows(app))
        if (matches(q, '${x.title} ${x.author}')) x,
    ];
    if (s.podcasts) {
      final ids = {for (final x in mine) x.id};
      final others = [
        for (final x in shows ?? const <Show>[])
          if (!ids.contains(x.id)) x,
      ];
      return [
        _title(app, s),
        SliverList.list(
          children: [
            for (final x in mine.take(_top)) ShowRow(x, follow: false),
            for (final x in others.take(_top)) ShowRow(x),
          ],
        ),
        if (shows == null)
          waiting
        else if (mine.isEmpty && others.isEmpty && episodes.isEmpty)
          line('No podcasts found'),
        if (episodes.isNotEmpty) EpisodeSliver(episodes.take(_top).toList()),
      ];
    }
    if (books.isEmpty && mine.isEmpty) return const [];
    // Whoever types a name wants the one who has it, and not all their books.
    final names = [
      for (final f in const [Facet.authors, Facet.series])
        for (final g in app.library.sections.bundles(f, s.lens))
          if (matches(q, g.name)) (f, g),
    ];
    final rows = <Widget>[
      for (final (f, g) in names.take(2)) BundleRow(g, f, lens: s.lens),
      for (final b in books.take(_top)) bookRow(b),
      for (final x in mine.take(_top)) ShowRow(x, follow: false),
    ];
    return [_title(app, s), SliverList.list(children: rows)];
  }

  List<Widget> _recent(BuildContext context) {
    final settings = App.of(context).settings;
    return [
      SliverToBoxAdapter(
        child: SectionTitle(
          'Recently Searched',
          top: 14,
          trailing: Tap(
            minSize: 32,
            onTap: settings.forgetSearches,
            child: Text('Clear', style: context.note),
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Chips<String?>({for (final s in settings.searches) s: s}, null, (
          s,
        ) {
          text.text = s!;
          typed(s);
        }),
      ),
    ];
  }
}

/// One place to look in, with pills for what the words are looked for in.
/// Without words it has everything there is.
class ScopePage extends StatefulWidget {
  const ScopePage(this.scope, {super.key, this.words = ''});
  final SearchScope scope;
  final String words;
  @override
  State<ScopePage> createState() => _ScopePageState();
}

class _ScopePageState extends State<ScopePage> with _Asks {
  SearchBy _by = SearchBy.all;

  @override
  bool get asks => widget.scope.podcasts;

  @override
  void initState() {
    super.initState();
    text.text = widget.words;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(look());
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), s = widget.scope;
    return WhileSeen(
      listenable: Listenable.merge([app.library, app.podcasts, app.downloads]),
      builder: (context) {
        final by = s.by(app), q = words;
        if (!by.contains(_by)) _by = SearchBy.all;
        final list = _list(app, q);
        return LargePage(
          title: s.title(app),
          slivers: [
            field(
              _by == SearchBy.all ? 'Search' : _by.label,
              autofocus: widget.words.isEmpty && !onDesk,
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Chips<SearchBy>(
                  {for (final b in by) b: b.label},
                  _by,
                  (b) => setState(() => _by = b),
                ),
              ),
            ),
            if (list.isEmpty)
              SliverToBoxAdapter(
                child: Empty(
                  q.isEmpty ? 'Nothing here yet' : 'Nothing found',
                  q.isEmpty
                      ? 'What this place has shows up here.'
                      : 'Try fewer letters, or another of the pills above.',
                  icon: CupertinoIcons.search,
                ),
              )
            else
              ...list,
          ],
        );
      },
    );
  }

  List<Widget> _list(Services app, String q) {
    final s = widget.scope, lib = app.library;
    bool has(String text) => q.isEmpty || matches(q, text);
    if (_by.facet case final facet?) {
      final names = [
        for (final g in lib.sections.bundles(facet, s.lens))
          if (has(g.name)) g,
      ];
      return [
        if (names.isNotEmpty)
          SliverList.builder(
            itemCount: names.length,
            itemBuilder: (_, i) => BundleRow(names[i], facet, lens: s.lens),
          ),
      ];
    }
    final all = _by == SearchBy.all;
    final books = !all && _by != SearchBy.titles
        ? const <Book>[]
        : lib.sorted([
            for (final b in s.books(app))
              if (all
                  ? q.isEmpty || _found(q, b)
                  : has('${b.title} ${b.subtitle}'))
                b,
          ]);
    final mine = !all && _by != SearchBy.shows && _by != SearchBy.hosts
        ? const <Show>[]
        : [
            for (final x in s.shows(app))
              if (has(switch (_by) {
                SearchBy.shows => x.title,
                SearchBy.hosts => x.author,
                _ => '${x.title} ${x.author}',
              }))
                x,
          ];
    return [
      if (books.isNotEmpty)
        SliverList.builder(
          itemCount: books.length,
          itemBuilder: (_, i) => bookRow(books[i]),
        ),
      if (mine.isNotEmpty) ...[
        if (s.podcasts && q.isNotEmpty || books.isNotEmpty)
          SliverToBoxAdapter(
            child: SectionTitle(
              s.podcasts ? 'Your Podcasts' : 'Podcasts',
              top: 14,
            ),
          ),
        SliverList.builder(
          itemCount: mine.length,
          itemBuilder: (_, i) => ShowRow(mine[i], follow: false),
        ),
      ],
      ..._episodes(app, q),
      ..._directory(q, {for (final x in mine) x.id}),
    ];
  }

  /// Episodes of the shows that are followed, newest first, and then others.
  List<Widget> _episodes(Services app, String q) {
    final s = widget.scope, pods = app.podcasts;
    if (_by != SearchBy.episodes && (_by != SearchBy.all || q.isEmpty)) {
      return const [];
    }
    final here = {for (final x in s.shows(app)) x.id};
    final mine = [
      for (final id in here)
        for (final e in pods.known(id))
          if (q.isEmpty || matches(q, e.title)) e,
    ]..sort((a, b) => b.published.compareTo(a.published));
    final ids = {for (final e in mine) e.id};
    final others = [
      for (final e in episodes)
        if (!ids.contains(e.id)) e,
    ];
    final few = _by == SearchBy.all ? 5 : 100;
    return [
      if (mine.isNotEmpty) ...[
        if (_by == SearchBy.all || others.isNotEmpty)
          SliverToBoxAdapter(
            child: SectionTitle(
              s.podcasts ? 'Your Episodes' : 'Episodes',
              top: 18,
              onTap: _by == SearchBy.all && mine.length > few
                  ? () => setState(() => _by = SearchBy.episodes)
                  : null,
            ),
          ),
        EpisodeSliver(mine.take(few).toList()),
      ],
      if (others.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionTitle('More Episodes', top: 18)),
        EpisodeSliver(others),
      ] else if (_by == SearchBy.episodes &&
          s.podcasts &&
          q.length > 1 &&
          shows == null)
        waiting,
    ];
  }

  /// Podcasts that are not followed yet.
  List<Widget> _directory(String q, Set<String> mine) {
    if (!widget.scope.podcasts || q.length < 2 || _by == SearchBy.episodes) {
      return const [];
    }
    final found = shows;
    if (found == null) return [waiting];
    final others = [
      for (final x in found)
        if (!mine.contains(x.id) &&
            (_by != SearchBy.hosts || matches(q, x.author)) &&
            (_by != SearchBy.shows || matches(q, x.title)))
          x,
    ];
    return [
      if (others.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: SectionTitle('Find New Podcasts', top: 18),
        ),
        SliverList.builder(
          itemCount: others.length,
          itemBuilder: (_, i) => ShowRow(others[i]),
        ),
      ],
    ];
  }
}
