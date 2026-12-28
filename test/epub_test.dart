import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cadence/reader/blocks.dart';
import 'package:cadence/reader/dom.dart';
import 'package:cadence/reader/epub.dart';
import 'package:cadence/reader/layout.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// A small book with one chapter for each body.
Uint8List makeEpub(List<String> bodies, {String css = '', String nav = ''}) {
  final zip = Archive();
  void add(String name, String text) =>
      zip.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles>'
        '</container>',
  );
  add('OPS/style.css', css);
  add(
    'OPS/book.opf',
    '<package xmlns:dc="x"><metadata><dc:title>A  Book</dc:title>'
        '<dc:creator>Someone</dc:creator></metadata><manifest>'
        '<item id="nav" href="nav.xhtml" properties="nav"/>'
        '${[for (var i = 0; i < bodies.length; i++) '<item id="c$i" href="text/c%20$i.xhtml"/>'].join()}'
        '</manifest><spine>'
        '${[for (var i = 0; i < bodies.length; i++) '<itemref idref="c$i"/>'].join()}'
        '</spine></package>',
  );
  add(
    'OPS/nav.xhtml',
    '<html><body><nav epub:type="toc" xmlns:epub="e"><ol>$nav</ol></nav>'
        '</body></html>',
  );
  for (final (i, b) in bodies.indexed) {
    add(
      'OPS/text/c $i.xhtml',
      '<?xml version="1.0"?><!DOCTYPE html><html><head><title/>'
          '<link rel="stylesheet" href="../style.css"/></head>$b</html>',
    );
  }
  return ZipEncoder().encodeBytes(zip);
}

const style = PageStyle(
  width: 330,
  height: 600,
  family: '',
  size: 18,
  lineHeight: 1.4,
  justify: true,
  bold: false,
  ink: Color(0xff000000),
  faint: Color(0xff888888),
  accent: Color(0xff0000ff),
);

void main() {
  test('reads what a book says about itself', () {
    final book = Epub.open(
      makeEpub(
        ['<body><p>One</p></body>', '<body><p id="x">Two</p></body>'],
        nav:
            '<li><a href="text/c%200.xhtml">First</a><ol><li>'
            '<a href="text/c%201.xhtml#x">Second</a></li></ol></li>',
      ),
    );
    expect((book.title, book.author), ('A Book', 'Someone'));
    expect(book.spine.map((s) => s.path), [
      'OPS/text/c 0.xhtml',
      'OPS/text/c 1.xhtml',
    ]);
    expect(book.headings.map((h) => (h.title, h.depth)), [
      ('First', 0),
      ('Second', 1),
    ]);
    expect(book.itemOf(book.headings[1].path), 1);
    expect(book.at(0).$1, 0);
    expect(book.at(1).$1, 1);
    expect(() => Epub.open(Uint8List(40)), throwsA(isA<EpubException>()));
  });

  test('text is laid out as the styles say', () {
    final c = Chapter.of(
      Epub.open(
        makeEpub(
          [
            '<body>\n<h1>The  <i>Title</i></h1>\n'
                '<p class="first">It was <b>a</b>\n dark&nbsp;night<sup>12</sup>.</p>'
                '<div class="mid"><p>Middle</p></div><p class="gone">x</p>'
                '<ol><li>One</li><li>Two</li></ol><hr/>'
                '<p>Line<br/>break <img src="a.png" alt="A"/> after</p>'
                '<p><img src="b.png" alt="B"/></p></body>',
          ],
          css:
              '.gone{display:none} .mid p {text-align:center;} '
              'p.first{text-indent:1.5em;margin:1em 0} /* x */',
        ),
      ),
      0,
    );
    final paras = c.blocks.whereType<Para>().toList();
    expect(paras.map((p) => p.text), [
      'The Title',
      'It was a dark\u00a0night¹².',
      'Middle',
      'One',
      'Two',
      'Line\nbreak \ufffc after',
    ]);
    expect(paras[0].heading, 1);
    expect(paras[0].runs.last.look.italic, isTrue);
    expect(paras[1].indent, 1.5);
    expect(paras[1].runs[1].look.bold, isTrue);
    expect(paras[2].align, TextAlign.center);
    for (final p in paras) {
      expect(
        p.runs.map((r) => p.text.substring(r.start, r.end)).join(),
        p.text,
      );
    }
    expect([paras[3].marker, paras[4].marker], ['1.', '2.']);
    expect(c.blocks.whereType<Line>().length, 1);
    expect((c.blocks.last as Picture).path, 'OPS/text/b.png');
  });

  test('places are named as EPUB readers name them', () {
    // The example of the EPUB CFI specification.
    final root = parseDocument(
      '<html><head/><body id="body01"><p>…</p><p>…</p><p>…</p><p>…</p>'
      '<p id="para05">xxx<em>yyy</em>0123456789</p></body></html>',
    );
    Point at(String cfi) => Cfi.parse(cfi)!.start(root)!;
    const base = 'epubcfi(/6/4[chap01ref]!/4[body01]/10[para05]';
    expect(Cfi.parse('$base/3:10)')!.item, 1);
    expect(((at('$base/3:10)').node) as Text).text, '0123456789');
    expect(at('$base/3:10)').offset, 10);
    expect((at('$base/1:3)').node as Text).text, 'xxx');
    expect((at('$base/2/1:0)').node as Text).text, 'yyy');
    expect(makeCfi(1, at('$base/3:4)')), 'epubcfi(/6/4!/4/10/3:4)');
    expect(
      makeCfi(1, at('$base/1:1)'), at('$base/3:4)')),
      'epubcfi(/6/4!/4/10,/1:1,/3:4)',
    );
    final range = Cfi.parse('$base,/2/1:1,/3:4)')!;
    expect((range.start(root)!.node as Text).text, 'yyy');
    expect(range.end(root)!.offset, 4);
    expect(Cfi.parse('nonsense'), isNull);
    expect(Cfi.parse('epubcfi(/6/4)')!.item, 1);
  });

  test('a place survives the trip to a CFI and back', () {
    final c = Chapter.of(
      Epub.open(
        makeEpub([
          '<body><div>\n  <p>First   paragraph\n here</p>\n  <p>Second '
              '<em>one <b>is</b></em> longer</p>\n</div></body>',
        ]),
      ),
      0,
    );
    for (final (b, block) in c.blocks.indexed) {
      for (var i = 0; i < (block as Para).text.length; i++) {
        final cfi = c.cfi(Spot(b, i));
        expect(c.find(Cfi.parse(cfi)!), Spot(b, i), reason: cfi);
      }
    }
    final (a, z) = c.range(
      Cfi.parse(c.cfi(const Spot(0, 6), const Spot(1, 9)))!,
    )!;
    expect(c.textBetween(a, z), 'paragraph here\nSecond on');
  });

  test('pages hold every line once', () {
    final words = [for (var i = 0; i < 4000; i++) 'word$i'].join(' ');
    final c = Chapter.of(
      Epub.open(
        makeEpub(['<body><h2>Title</h2><p>$words</p><p>End.</p></body>']),
      ),
      0,
    );
    final set = SetChapter(c, style, (_) => null);
    expect(set.pages.length, greaterThan(20));
    final text = set.pages.map((p) => p.text).join(' ');
    expect(text.split(RegExp(r'\s+')), ['Title', ...words.split(' '), 'End.']);
    for (final p in set.pages) {
      final last = p.pieces.last;
      expect(last.y + last.height, lessThanOrEqualTo(style.height + 1));
      expect(set.pageOf(p.start), set.pages.indexOf(p));
    }
    // A place on a page is found again from its rectangle.
    final page = set.pages[3];
    final spot = page.spotAt(const Offset(100, 200))!;
    expect(set.pageOf(spot), 3);
    final r = page.rects(spot, Spot(spot.block, spot.offset + 3));
    expect(r.single.top, lessThan(201));
    expect(r.single.bottom, greaterThan(199));
  });
}
