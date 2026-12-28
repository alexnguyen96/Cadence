import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import 'book_edit.dart';
import 'book_page.dart';
import 'covers.dart';
import 'home.dart';
import 'player.dart';
import 'podcast_pages.dart' show openLink;
import 'reader.dart';
import 'theme.dart';
import 'widgets.dart';

/// Reads or plays a book: whichever it is, or else what was done last.
Future<void> openBook(BuildContext context, Book b) async {
  final app = App.of(context), p = app.library.place(b.id);
  if (b.opens && (!b.audio || (p?.read ?? 0) > 0 && p!.read >= p.heard)) {
    return openReader(context, b);
  }
  if (b.audio) return listen(context, b);
  await push(context, BookPage(b));
}

Future<void> listen(BuildContext context, Book b, {double? at}) async {
  unawaited(App.of(context).player.playBook(b, at: at));
  await openPlayer(context);
}

/// What the three dots beside a book offer. The book's own [page] has the ones
/// that are not needed often as well.
List<MenuItem> bookMenu(BuildContext context, Book b, {bool page = true}) {
  final app = App.of(context), lib = app.library;
  final p = lib.place(b.id), status = lib.status(b);
  final done = p?.finished ?? false;
  final want = status == ReadStatus.want;
  final local = b.account == Account.device.id;
  final may = lib.desk(b)?.known;
  final here =
      app.downloads.has('audio:${b.id}') ||
      !local && app.downloads.has('text:${b.id}');
  final on = [
    'audio:${b.id}',
    'text:${b.id}',
  ].where((k) => app.downloads.progress(k) != null).firstOrNull;
  return [
    if (page)
      MenuItem(
        'About This Book',
        () => Home.open(BookPage(b)),
        icon: CupertinoIcons.info_circle,
      ),
    if (b.audio)
      MenuItem(
        'Listen',
        () => listen(context, b),
        icon: CupertinoIcons.headphones,
      ),
    if (b.opens)
      MenuItem('Read', () => openReader(context, b), icon: CupertinoIcons.book),
    MenuItem(
      want ? 'Don’t Want to Read' : 'Want to Read',
      () => lib.setStatus(b, want ? ReadStatus.unread : ReadStatus.want),
      icon: want
          ? CupertinoIcons.minus_circle
          : CupertinoIcons.arrow_right_circle,
      apart: true,
    ),
    MenuItem(
      done ? 'Mark as Not Finished' : 'Mark as Finished',
      () => lib.setFinished(b, !done),
      icon: done
          ? CupertinoIcons.arrow_counterclockwise
          : CupertinoIcons.checkmark_circle,
    ),
    if (status.open)
      MenuItem(
        b.audio && !b.readable
            ? 'Remove from Continue Listening'
            : 'Remove from Continue Reading',
        () => lib.setStatus(b, ReadStatus.onHold),
        icon: CupertinoIcons.pause_circle,
      ),
    MenuItem(
      'Status…',
      () => showPages(context, StatusSheet(b)),
      icon: CupertinoIcons.flag,
    ),
    if (!local && on != null)
      MenuItem(
        'Stop the Download',
        () => app.downloads.stop(on),
        icon: CupertinoIcons.stop_circle,
        apart: true,
      )
    else if (!local) ...[
      if (b.audio && !app.downloads.has('audio:${b.id}'))
        MenuItem(
          'Download Audiobook',
          () => download(context, b, audio: true),
          icon: CupertinoIcons.cloud_download,
          apart: true,
        ),
      if (b.opens && !app.downloads.has('text:${b.id}'))
        MenuItem(
          'Download Book',
          () => download(context, b, audio: false),
          icon: CupertinoIcons.cloud_download,
          apart: !b.audio,
        ),
    ],
    if (here)
      MenuItem(
        'Remove Download',
        () => lib.removeDownloads(b),
        icon: CupertinoIcons.trash,
        apart: true,
      ),
    if (may?.edit ?? false) ...[
      MenuItem(
        'Edit Details…',
        () => showPages(context, EditSheet(b)),
        icon: CupertinoIcons.pencil,
        apart: true,
      ),
      if (b.audio)
        MenuItem(
          'Edit Chapters…',
          () => showPages(context, ChapterSheet(b)),
          icon: CupertinoIcons.list_number,
        ),
    ],
    if (p != null && p.fraction > 0)
      MenuItem(
        'Reset Progress…',
        () => resetProgress(context, b),
        icon: CupertinoIcons.gobackward,
        apart: !(may?.edit ?? false),
      ),
    if (!page) ...[
      if ((may?.send ?? false) && b.readable)
        MenuItem(
          'Send to E-Reader…',
          () => showPages(context, SendSheet(b)),
          icon: CupertinoIcons.paperplane,
        ),
      MenuItem(
        b.audio && !b.readable ? 'Look Up on Audible' : 'Look Up on Goodreads',
        () => openLink(
          '${b.audio && !b.readable ? 'https://www.audible.com/search?keywords=' : 'https://www.goodreads.com/search?q='}'
          '${Uri.encodeQueryComponent('${b.title} ${b.authors.firstOrNull ?? ''}'.trim())}',
        ),
        icon: CupertinoIcons.globe,
      ),
    ],
    if (local)
      MenuItem(
        'Delete…',
        () async {
          if (await confirm(
            context,
            'Delete “${b.title}”?',
            'The file, its place and its highlights are removed from this '
                'device.',
            'Delete',
          )) {
            await lib.removeLocal(b);
          }
        },
        icon: CupertinoIcons.trash,
        destructive: true,
        apart: true,
      ),
  ];
}

Future<void> download(
  BuildContext context,
  Book b, {
  required bool audio,
}) async {
  final app = App.of(context);
  final ok = await (audio
      ? app.library.fetchAudio(b)
      : app.library.fetchText(b));
  final problem = app.downloads.problem('${audio ? 'audio' : 'text'}:${b.id}');
  if (!ok && problem != null && context.mounted) say(context, problem);
}

/// What there is to say about a book, in as few words as Books uses.
class BookState extends StatelessWidget {
  const BookState(this.book, {super.key});
  final Book book;

  static bool _isNew(Book b) => DateTime.now().difference(b.added).inDays < 14;

  /// Whether there is anything to say.
  static bool speaks(BuildContext context, Book b) {
    final s = App.of(context).library.status(b);
    return !s.open &&
        (s != ReadStatus.unread ||
            _isNew(b) ||
            b.audio && !b.readable && b.duration > 0);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors, p = App.of(context).library.place(book.id);
    if (p?.finished ?? false) {
      return Text('Finished', style: context.note, maxLines: 1);
    }
    final status = App.of(context).library.status(book);
    // How far it is shows on the cover.
    if (status.open) return const SizedBox();
    if (status != ReadStatus.unread) {
      return Text(
        status.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.note,
      );
    }
    if (_isNew(book)) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(
          color: c.ink,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          'NEW',
          style: context.note.copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: c.paper,
          ),
        ),
      );
    }
    return Text(
      book.audio && !book.readable && book.duration > 0
          ? span(book.duration)
          : '',
      style: context.note,
    );
  }
}

/// The small sign for what is on a server only, or on its way.
class CloudSign extends StatelessWidget {
  const CloudSign(this.book, {super.key});
  final Book book;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    if (book.account == Account.device.id) return const SizedBox();
    return ListenableBuilder(
      listenable: app.downloads,
      builder: (context, _) {
        for (final key in ['audio:${book.id}', 'text:${book.id}']) {
          final p = app.downloads.progress(key);
          if (p != null) {
            return Tap(
              label: 'Stop the download',
              minSize: 30,
              onTap: () => app.downloads.stop(key),
              child: Ring(p, size: 17, stroke: 2, color: context.colors.dim),
            );
          }
        }
        final key = book.audio ? 'audio:${book.id}' : 'text:${book.id}';
        if (app.downloads.has(key) || !book.audio && !book.opens) {
          return const SizedBox();
        }
        return IconTap(
          CupertinoIcons.cloud_download,
          label: 'Download',
          size: 17,
          room: 30,
          color: context.colors.dim,
          onTap: () => download(context, book, audio: book.audio),
        );
      },
    );
  }
}

/// A book as a line of a list.
class BookRow extends StatelessWidget {
  const BookRow(this.book, {super.key, this.onTap});
  final Book book;
  final VoidCallback? onTap;

  /// Its format and its number in the series, and from which server it is when
  /// there are several.
  String _about(Library lib) => [
    if (book.audio && !book.readable) 'Audiobook',
    if (book.format ?? book.sound case final f when f.isNotEmpty)
      f.toUpperCase(),
    if (book.number.isNotEmpty) '#${book.number}',
    if (lib.manyOrigins) lib.nameOf(lib.accountOf(book)),
  ].join(' · ');

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap ?? () => openBook(context, book),
    child: Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            height: 74,
            child: CoverView(
              App.of(context).library.cover(book),
              title: book.title,
              square: book.audio && !book.readable,
              radius: 3,
              over: CoverMarks(book, small: true),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tap(
                  onTap: () => push(context, BookPage(book)),
                  child: Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(fontSize: 16),
                  ),
                ),
                if (book.author.isNotEmpty)
                  Builder(
                    builder: (context) => Tap(
                      onTap: () => openAuthor(context, book),
                      child: Text(
                        book.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.small.copyWith(
                          color: context.colors.dim,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    BookState(book),
                    if (_about(App.of(context).library) case final about
                        when about.isNotEmpty)
                      Expanded(
                        child: Text(
                          BookState.speaks(context, book) ? '  $about' : about,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.note,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          CloudSign(book),
          MoreButton(
            color: context.colors.dim,
            items: () => bookMenu(context, book),
          ),
        ],
      ),
    ),
  );
}

/// Books in a line that scrolls sideways.
class BookStrip extends StatelessWidget {
  const BookStrip(this.books, {super.key, this.height = 190});
  final List<Book> books;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height + BookTile.names(context),
    child: Sideways(
      (controller) => ListView.separated(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: books.length,
        separatorBuilder: (_, _) => const SizedBox(width: 20),
        itemBuilder: (context, i) => SizedBox(
          width: books[i].audio && !books[i].readable
              ? height * .8
              : height * 2 / 3,
          child: BookTile(books[i]),
        ),
      ),
    ),
  );
}
