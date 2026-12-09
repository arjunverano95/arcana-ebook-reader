import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/formats/src/file_source.dart';
import 'package:arcana_ebook_reader/formats/src/images.dart';
import 'package:arcana_ebook_reader/formats/src/kf8.dart' show svgReplacement;
import 'package:arcana_ebook_reader/formats/src/xhtml.dart'
    show htmlToXhtmlBody;
import 'package:arcana_ebook_reader/formats/src/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Imports [rel], checks the shape every converted result shares, and
/// returns it with the structural summary of its EPUB.
(ImportResult, EpubSummary) converted(
  String rel,
  BookFormat format, {
  String out = 'convert',
}) {
  final r = imp(fixture(rel), out: out);
  expect(r.format, format);
  expect(r.converted, isTrue);
  expect(r.reader, ReaderKind.epub);
  expect(r.converterVersion, converterVersion);
  expect(r.readablePath.split(sep).last, '${r.sha256}.v$converterVersion.epub');
  expect(
    r.readablePath,
    convertedPathFor(r.sha256, converterVersion, booksDir: outDir(out).path),
  );
  final s = expectValidEpub(r.readablePath);
  // The converted book re-imports as an EPUB with the same metadata.
  final again = imp(File(r.readablePath), out: '$out-again');
  expect(again.format, BookFormat.epub);
  expect(again.metadata.title, r.metadata.title);
  expect(again.metadata.authors, r.metadata.authors);
  expect(again.metadata.cover, r.metadata.cover);
  return (r, s);
}

String bodyText(EpubSummary s) =>
    s.spine.map((p) => s.docs[p] ?? '').join('\n');

Map<String, String> contentDocs(EpubSummary s) => {
  for (final p in s.spine) p: s.docs[p]!,
};

/// A small valid EPUB 3 whose OPF `<metadata>` is [metadata] (the OPF replaces
/// the one [miniEpub] writes: a later entry of the same name wins).
Uint8List epubWithMetadata(String metadata) => miniEpub(
  extra: {
    'OEBPS/content.opf':
        '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">x</dc:identifier>$metadata</metadata>'
        '<manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest>'
        '<spine><itemref idref="c"/></spine></package>',
  },
);

void expectCover(BookMetadata m, String mime) {
  expect(m.cover, isNotNull, reason: 'no cover');
  expect(sniffImage(m.cover!)?.mime, mime);
  expect(m.coverMediaType, mime);
}

void main() {
  group('EPUB is inspected, not converted', () {
    test('alice.epub', () {
      final r = imp(fixture('epub/alice.epub'));
      expect(r.format, BookFormat.epub);
      expect(r.converted, isFalse);
      expect(r.readablePath, fixture('epub/alice.epub').path);
      expect(r.metadata.title, "Alice's Adventures in Wonderland");
      expect(r.metadata.authors, ['Lewis Carroll']);
      expect(r.metadata.language, 'en');
      expectCover(r.metadata, 'image/jpeg');
    });
  });

  group('item 2: TXT -> EPUB 3', () {
    test('UTF-8 with CRLF: file-name title, chapters split on headings', () {
      final (r, s) = converted('txt/pride-utf8.txt', BookFormat.txt);
      expect(r.metadata.title, 'pride-utf8');
      expect(r.metadata.authors, <String>[]);
      expect(r.metadata.language, isNull);
      expect(s.navLabels, containsAll(['CHAPTER II.', 'CHAPTER III.']));
      expect(s.spine.length, greaterThan(2));
      expect(bodyText(s), contains('It is a truth universally acknowledged'));
      expect(r.warnings, isEmpty);
    });
    test('a UTF-8 BOM and LF line ends give the same documents', () {
      final (_, a) = converted(
        'txt/pride-utf8.txt',
        BookFormat.txt,
        out: 'bom-a',
      );
      final (_, b) = converted(
        'txt/pride-utf8-bom.txt',
        BookFormat.txt,
        out: 'bom-b',
      );
      expect(contentDocs(b), contentDocs(a));
    });
    test('UTF-16LE with a BOM', () {
      final (r, s) = converted('txt/pride-utf16le-bom.txt', BookFormat.txt);
      expect(r.metadata.title, 'pride-utf16le-bom');
      // the fixture is the first 500 lines of the stripped text: the preface
      expect(
        bodyText(s),
        contains(
          'The plot, though not elaborate, is almost regular enough for Fielding; '
          'hardly a character, hardly an incident could be retrenched without loss to the story.',
        ),
      );
    });
    test('UTF-16BE without a BOM (NUL pattern)', () {
      final (r, _) = converted('txt/pride-utf16be.txt', BookFormat.txt);
      expect(r.metadata.title, 'pride-utf16be');
    });
    test('windows-1252 French (the Latin-1 fallback family)', () {
      final (r, s) = converted('txt/dumas-cp1252.txt', BookFormat.txt);
      expect(r.metadata.title, 'dumas-cp1252');
      expect(r.metadata.authors, <String>[]);
      expect(bodyText(s), allOf(contains('é'), contains('à')));
      expect(bodyText(s), isNot(contains('�')));
    });
    test('windows-1251 and KOI8-R decode to the same Russian text', () {
      final (a, sa) = converted(
        'txt/pushkin-cp1251.txt',
        BookFormat.txt,
        out: 'ru-a',
      );
      final (b, sb) = converted(
        'txt/pushkin-koi8r.txt',
        BookFormat.txt,
        out: 'ru-b',
      );
      expect(a.metadata.title, 'pushkin-cp1251');
      expect(a.metadata.language, isNull);
      expect(b.metadata.title, 'pushkin-koi8r');
      expect(b.metadata.language, isNull);
      // KOI8-R has no — “ ” ™, which were dropped when that file was made,
      // so compare the Cyrillic: every letter, in order.
      String cyr(EpubSummary s) =>
          RegExp('[Ѐ-ӿ]').allMatches(bodyText(s)).map((m) => m.group(0)).join();
      expect(cyr(sa).length, greaterThan(1000));
      expect(cyr(sb), cyr(sa));
    });
    test('Shift_JIS and EUC-JP Japanese', () {
      final (a, sa) = converted(
        'txt/rashomon-sjis.txt',
        BookFormat.txt,
        out: 'ja-a',
      );
      final (b, sb) = converted(
        'txt/rashomon-eucjp.txt',
        BookFormat.txt,
        out: 'ja-b',
      );
      expect(a.metadata.title, 'rashomon-sjis');
      expect(b.metadata.title, 'rashomon-eucjp');
      expect(a.metadata.language, 'ja');
      expect(bodyText(sa), contains('下人'));
      expect(bodyText(sb), contains('下人'));
    });
    test('GBK Chinese', () {
      final (r, s) = converted('txt/xiyouji-gbk.txt', BookFormat.txt);
      expect(r.metadata.title, 'xiyouji-gbk');
      expect(r.metadata.language, 'zh');
      expect(bodyText(s), isNot(contains('�')));
    });
    test('whitespace-only text is empty', () {
      expect(
        importError(scratch('txt/blank.txt', '  \r\n\t\n   \n'.codeUnits)),
        isImportError(ImportErrorKind.empty),
      );
    });
    test('markup in text is escaped, not interpreted', () {
      final (_, s) = (() {
        final r = imp(
          scratch(
            'txt/markup.txt',
            '<b>bold?</b> & <script>alert(1)</script>\n\nSecond paragraph.\n'
                .codeUnits,
          ),
        );
        return (r, expectValidEpub(r.readablePath));
      })();
      expect(bodyText(s), contains('&lt;script&gt;'));
      expect(bodyText(s), isNot(contains('<script')));
    });
  });

  group('item 3: MOBI / PalmDOC -> EPUB 3', () {
    test('MOBI 7 width/height: a negative width is a hanging indent', () {
      final hanging = htmlToXhtmlBody('<p width="-24pt">x</p>');
      expect(hanging, contains('text-indent: -24pt'));
      expect(hanging, contains('margin-left: 24pt'));

      final positive = htmlToXhtmlBody('<p width="2em">x</p>');
      expect(positive, contains('text-indent: 2em'));
      expect(positive, isNot(contains('margin-left')));

      final bare = htmlToXhtmlBody('<p width="-30">x</p>');
      expect(bare, contains('text-indent: -30px'));
      expect(bare, contains('margin-left: 30px'));

      final both = htmlToXhtmlBody('<p height="1em" width="-12pt">x</p>');
      expect(both, contains('margin-top: 1em'));
      expect(both, contains('text-indent: -12pt'));
      expect(both, contains('margin-left: 12pt'));

      final img = htmlToXhtmlBody('<p><img src="a.jpg" width="-5"/></p>');
      expect(img, isNot(contains('text-indent')));
      expect(img, isNot(contains('margin-left')));
    });
    test('MOBI 7 (alice.mobi): title, author, cover, images, TOC', () {
      final (r, s) = converted('mobi7/alice.mobi', BookFormat.mobi7);
      expect(r.metadata.title, "Alice's Adventures in Wonderland");
      expect(r.metadata.authors, ['Lewis Carroll']);
      expect(r.metadata.language, 'en');
      expectCover(r.metadata, 'image/jpeg');
      expect(s.images, 1); // PG #11 has one picture, the cover
      expect(s.opf, contains('properties="cover-image"'));
      expect(s.navLabels.length, greaterThanOrEqualTo(12));
      expect(bodyText(s), contains('Down the Rabbit-Hole'));
    });
    test('KF8 / AZW3 (alice.azw3): title, author, cover, images, TOC', () {
      final (r, s) = converted('kf8/alice.azw3', BookFormat.kf8);
      expect(r.metadata.title, "Alice's Adventures in Wonderland");
      expect(r.metadata.authors, ['Lewis Carroll']);
      expectCover(r.metadata, 'image/jpeg');
      expect(s.images, 1);
      expect(s.opf, contains('properties="cover-image"'));
      expect(s.navLabels.length, greaterThanOrEqualTo(12));
      expect(bodyText(s), contains('Down the Rabbit-Hole'));
    });
    test(
      'KF8 cover: the SVG flow is inlined, named, and no flow file remains',
      () {
        final (r, s) = converted(
          'kf8/alice.azw3',
          BookFormat.kf8,
          out: 'kf8-cover',
        );
        final cover = s.docs[s.spine.first]!;
        expect(cover, contains('<svg'));
        expect(
          cover,
          contains('role="img" aria-label="Alice\'s Adventures in Wonderland"'),
        );
        expect(
          RegExp(r'<image\b[^>]*xlink:href="images/img00000\.jpg"')
              .hasMatch(cover),
          isTrue,
          reason: cover,
        );
        expect(cover, isNot(contains('flow004')));
        // the flow's stylesheets stay under flows/; no src, alt or label may name a flow
        expect(
          RegExp(r'\b(?:src|alt|aria-label)="[^"]*flow').hasMatch(cover),
          isFalse,
          reason: cover,
        );
        expect(cover, isNot(contains('<img')));
        expect(cover, contains('viewBox="0 0 800 1104"'));
        expect(s.opf, contains('href="images/img00000.jpg"'));
        expect(s.opf, isNot(contains('image/svg+xml')));
        expect(RegExp(r'href="flows/[^"]*\.svg"').hasMatch(s.opf), isFalse);
        final name = s.spine.first.split('/').last;
        expect(
          RegExp('<item [^>]*href="$name"[^>]*/>').firstMatch(s.opf)?.group(0),
          contains('properties="svg"'),
        );
        for (final d in s.docs.values) {
          for (final m in RegExp(r'<img\b[^>]*>').allMatches(d)) {
            expect(m.group(0), isNot(contains('src="flows/')));
          }
        }
        final fs = FileSource.open(File(r.readablePath));
        try {
          final names = ZipReader.open(fs).entries.map((e) => e.name);
          expect(names, contains('OEBPS/images/img00000.jpg'));
          expect(
            names.where((n) => n.contains('flows/') && n.endsWith('.svg')),
            isEmpty,
          );
        } finally {
          fs.close();
        }
      },
    );
    test('KF8 cover accessible name: alt, empty alt, non-cover, cover title', () {
      const svg =
          '<?xml version="1.0" encoding="UTF-8" standalone="no"?>\n<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">\n'
          '<!-- cover --><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" height="100%" '
          'preserveAspectRatio="xMidYMid meet" version="1.1" viewBox="0 0 800 1104" width="100%" class="calibre">'
          '<image width="800" height="1104" xlink:href="images/img00000.jpg"/></svg>';
      String? make(String img, {bool cover = false, String title = 'T'}) =>
          svgReplacement(img, svg, isCover: cover, title: title);
      final alt = make(
        '<img src="kindle:flow:0004?mime=image/svg+xml" alt="Tom &amp; &quot;Jerry&quot;"/>',
      )!;
      expect(
        alt,
        contains('role="img" aria-label="Tom &amp; &quot;Jerry&quot;"'),
      );
      expect(alt, startsWith('<svg '));
      expect(alt, isNot(contains('<?xml')));
      expect(alt, isNot(contains('DOCTYPE')));
      expect(alt, isNot(contains('<!--')));
      expect(alt, endsWith('</svg>'));
      expect(alt, contains('viewBox="0 0 800 1104"'));
      expect(alt, contains('preserveAspectRatio="xMidYMid meet"'));
      expect(alt, contains('width="100%"'));
      const hidden = ' aria-hidden="true"';
      expect(make('<img src="x" alt=""/>'), contains(hidden));
      expect(make('<img src="x" alt=""/>', cover: true), contains(hidden));
      expect(make('<img src="x"/>'), contains(hidden));
      expect(make('<img src="x"/>'), isNot(contains('role=')));
      expect(
        make('<img src="x"/>', cover: true, title: 'A & B "C"'),
        contains('role="img" aria-label="A &amp; B &quot;C&quot;"'),
      );
      expect(make('<img src="x"/>', cover: true, title: ''), contains(hidden));
      // id and aid ride along unless the root has its own
      final ids = make('<img src="x" id="c" aid="7"/>')!;
      expect(ids, contains(' id="c"'));
      expect(ids, contains(' aid="7"'));
      expect(
        svgReplacement(
          '<img id="c"/>',
          svg.replaceFirst('<svg ', '<svg id="mine" '),
          isCover: false,
          title: '',
        )!,
        allOf(contains('id="mine"'), isNot(contains('id="c"'))),
      );
      // svg: prefixes go, an SVG with no root is refused
      final prefixed = svgReplacement(
        '<img/>',
        '<svg:svg xmlns:svg="http://www.w3.org/2000/svg"><svg:image/></svg:svg>',
        isCover: false,
        title: '',
      )!;
      expect(
        prefixed,
        allOf(
          startsWith('<svg '),
          contains('<image/>'),
          endsWith('</svg>'),
          contains('xmlns="http://www.w3.org/2000/svg"'),
        ),
      );
      expect(
        svgReplacement('<img/>', 'not svg', isCover: false, title: ''),
        isNull,
      );
    });
    test('PalmDOC uncompressed and LZ77 decode to the same documents', () {
      final (a, sa) = converted(
        'palmdoc/pride-none.pdb',
        BookFormat.palmDoc,
        out: 'pd-a',
      );
      final (b, sb) = converted(
        'palmdoc/pride-lz77.pdb',
        BookFormat.palmDoc,
        out: 'pd-b',
      );
      expect(a.metadata.title, 'Pride and Prejudice');
      expect(b.metadata.authors, <String>[]);
      expect(contentDocs(sb), contentDocs(sa));
      // and the same text as the plain .txt it was built from
      final (_, st) = converted(
        'txt/pride-utf8.txt',
        BookFormat.txt,
        out: 'pd-txt',
      );
      expect(contentDocs(sa), contentDocs(st));
    });
  });

  group('item 4: FB2 and FB2.ZIP -> EPUB 3', () {
    test(
      'pride.fb2: metadata, cover, nested TOC, notes, table, poem, image',
      () {
        final (r, s) = converted('fb2/pride.fb2', BookFormat.fb2);
        final m = r.metadata;
        expect(m.title, 'Pride and Prejudice');
        expect(m.authors, ['Jane Austen']);
        expect(m.language, 'en');
        expect(m.publisher, 'Arcana Fixtures');
        expect(m.description, contains('first three chapters'));
        expectCover(m, 'image/png');
        expect(
          s.navLabels,
          containsAll(['Volume I', 'Chapter I', 'Chapter II', 'Chapter III']),
        );
        final text = s.docs.values.join('\n');
        expect(text, contains('<table'));
        expect(text, contains('A note, for the note-reference test.'));
        expect(text, contains('<img'));
        expect(text, contains('Mrs. Bennet—a note follows.'));
        expect(r.warnings, isEmpty);
      },
    );
    test('pride.fb2.zip gives the same book as pride.fb2', () {
      final (a, sa) = converted('fb2/pride.fb2', BookFormat.fb2, out: 'fbz-a');
      final (b, sb) = converted(
        'fb2zip/pride.fb2.zip',
        BookFormat.fb2Zip,
        out: 'fbz-b',
      );
      expect(b.metadata.title, a.metadata.title);
      expect(b.metadata.cover, a.metadata.cover);
      expect(sb.docs, sa.docs);
    });
    test('windows-1251 declared in the XML prolog', () {
      final (r, s) = converted('fb2/pushkin-cp1251.fb2', BookFormat.fb2);
      expect(r.metadata.title, 'Красавице, которая нюхала табак');
      expect(r.metadata.authors, ['Александр Сергеевич Пушкин']);
      expect(r.metadata.language, 'ru');
      expect(bodyText(s), contains('табак'));
    });
    test('ids that are not XML names (space, %, colon, digit first, Cyrillic) still link', () {
      final src = utf8
          .decode(fixtureBytes('fb2/pride.fb2'))
          .replaceAll('"n1"', '"note 1%:x"')
          .replaceAll('"#n1"', '"#note 1%:x"')
          .replaceAll('chapter-1"', '1-глава"');
      final r = imp(scratch('ids/pride.fb2', utf8.encode(src)), out: 'ids');
      final s = expectValidEpub(
        r.readablePath,
      ); // every fragment must land on an id
      final all = s.docs.values.join('\n');
      expect(all, contains('id="note_00201_0025_003ax"'));
      expect(all, contains('#note_00201_0025_003ax"'));
      expect(all, contains('id="_1-_0433_043b_0430_0432_0430"'));
      expect(all, contains('#_1-_0433_043b_0430_0432_0430"'));
      expect(r.warnings, isEmpty);
    });
  });

  group('item 5: metadata for the formats that are not converted', () {
    test('PDF, classic xref: PDFDocEncoding title, author, page count', () {
      final m = imp(fixture('pdf/classic.pdf')).metadata;
      expect(m.title, 'Café Society — (an excerpt)');
      expect(m.authors, ['Jane Austen']);
      expect(m.pageCount, 3);
    });
    test('PDF: UTF-16BE strings', () {
      final m = imp(fixture('pdf/utf16.pdf')).metadata;
      expect(m.title, 'Война и мир');
      expect(m.authors, ['Лев Толстой']);
    });
    test('PDF: the newest incremental update wins', () {
      expect(
        imp(fixture('pdf/incremental.pdf')).metadata.title,
        'Second Edition',
      );
    });
    test('PDF 1.5: object stream + predicted xref stream', () {
      final m = imp(fixture('pdf/xrefstream.pdf')).metadata;
      expect(m.title, 'Moby Dick; or, The Whale');
      expect(m.authors, ['Herman Melville']);
      expect(m.pageCount, 2);
    });
    test('PDF: encrypted -> file-name title and a warning, not an error', () {
      final r = imp(fixture('pdf/encrypted.pdf'));
      expect(r.metadata.title, 'encrypted');
      expect(r.metadata.pageCount, 3);
      expect(r.warnings.single, contains('encrypted'));
    });
    test('PDF: a damaged xref is rebuilt by scanning, with a warning', () {
      final r = imp(fixture('pdf/broken-xref.pdf'));
      expect(r.metadata.title, 'Found By Scanning');
      expect(r.warnings.single, contains('scanning'));
    });
    test('PDF is not converted', () {
      final r = imp(fixture('pdf/classic.pdf'));
      expect(r.converted, isFalse);
      expect(r.reader, ReaderKind.pdf);
      expect(r.readablePath, fixture('pdf/classic.pdf').path);
    });
    test(
      'CBZ with ComicInfo: series title, writers, FrontCover page, page count',
      () {
        final r = imp(fixture('cbz/comic.cbz'));
        expect(r.reader, ReaderKind.cbz);
        expect(r.converted, isFalse);
        final m = r.metadata;
        expect(m.title, 'Test Strips #1');
        expect(m.authors, ['Ann One', 'Bob Two']);
        expect(m.language, 'en');
        expect(m.pageCount, 3);
        // pages sort naturally (p1, p2, p10); FrontCover is Image 1 = p2.png
        final fs = FileSource.open(fixture('cbz/comic.cbz'));
        final zip = ZipReader.open(fs);
        final p2 = zip.read(zip.find('Issue 1/p2.png')!, maxBytes: 1 << 20);
        fs.close();
        expect(m.cover, p2);
      },
    );
    test('CBZ without ComicInfo: file-name title, first page as cover', () {
      final m = imp(fixture('cbz/plain.cbz')).metadata;
      expect(m.title, 'plain');
      expect(m.pageCount, 2);
      final fs = FileSource.open(fixture('cbz/plain.cbz'));
      final zip = ZipReader.open(fs);
      expect(m.cover, zip.read(zip.find('001.png')!, maxBytes: 1 << 20));
      fs.close();
    });
  });

  group('XML entities in metadata decode (AC4, m4)', () {
    test(
      'EPUB: &amp; and a numeric reference in the OPF title and creators',
      () {
        final r = imp(
          scratch(
            'entity/amp.epub',
            epubWithMetadata(
              '<dc:title>Pride &amp; Prejudice</dc:title><dc:creator>Smith &amp; Wesson</dc:creator>'
              '<dc:creator>Ren&#233; Descartes</dc:creator><dc:language>en</dc:language>',
            ),
          ),
        );
        expect(r.format, BookFormat.epub);
        expect(r.metadata.title, 'Pride & Prejudice');
        expect(r.metadata.authors, ['Smith & Wesson', 'René Descartes']);
      },
    );
    test('FB2: &amp; in book-title, and in an author name', () {
      const fb2 =
          '<?xml version="1.0" encoding="UTF-8"?>\n'
          '<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0"><description><title-info>'
          '<genre>prose_classic</genre><author><first-name>Smith &amp; Wesson</first-name><last-name>Austen</last-name></author>'
          '<book-title>Pride &amp; Prejudice</book-title><lang>en</lang></title-info></description>'
          '<body><section><title><p>One</p></title><p>It is a truth universally acknowledged.</p></section></body></FictionBook>';
      final r = imp(scratch('entity/amp.fb2', utf8.encode(fb2)));
      expect(r.format, BookFormat.fb2);
      expect(r.metadata.title, 'Pride & Prejudice');
      expect(r.metadata.authors, ['Smith & Wesson Austen']);
      expectValidEpub(r.readablePath);
      // the converted book carries the decoded title, escaped once
      expect(
        imp(File(r.readablePath), out: 'entity-again').metadata.title,
        'Pride & Prejudice',
      );
    });
  });

  group('EPUB cover: cover-image, then meta cover, then the heuristic (R8)', () {
    // Two different images, told apart by their bytes and their media types.
    final png = Uint8List.fromList([
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      1,
      1,
      1,
      1,
    ]);
    final gif = Uint8List.fromList([...'GIF89a'.codeUnits, 2, 2, 2, 2]);

    /// An EPUB whose manifest holds `one.png` (a PNG) and `two.gif` (a GIF)
    /// under [oneItem] and [twoItem] (the `<item .../>` tags), with [meta]
    /// extra `<metadata>` children, at OPF [version].
    File coverEpub(
      String name, {
      String version = '3.0',
      required String oneItem,
      required String twoItem,
      String meta = '',
    }) {
      final opf =
          '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="$version" unique-identifier="id">'
          '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">x</dc:identifier><dc:title>Covers</dc:title>'
          '<dc:language>en</dc:language>$meta</metadata><manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/>'
          '$oneItem$twoItem</manifest><spine><itemref idref="c"/></spine></package>';
      return scratch(
        'cover/$name.epub',
        zipBytes(
          {
            'mimetype': 'application/epub+zip'.codeUnits,
            'META-INF/container.xml':
                '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                        '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'
                    .codeUnits,
            'OEBPS/content.opf': opf.codeUnits,
            'OEBPS/c.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c</title></head><body><p>Hi</p></body></html>'
                .codeUnits,
            'OEBPS/one.png': png,
            'OEBPS/two.gif': gif,
          },
          stored: {'mimetype'},
        ),
      );
    }

    BookMetadata coverOf(File f) {
      final r = imp(f, out: 'cover');
      expect(r.format, BookFormat.epub);
      expect(r.warnings, isEmpty);
      return r.metadata;
    }

    void expectPng(BookMetadata m) {
      expect(m.cover, png);
      expect(m.coverMediaType, 'image/png');
    }

    void expectGif(BookMetadata m) {
      expect(m.cover, gif);
      expect(m.coverMediaType, 'image/gif');
    }

    String item(String id, String href, String type, {String props = ''}) =>
        '<item id="$id" href="$href" media-type="$type"${props.isEmpty ? '' : ' properties="$props"'}/>';

    test(
      'EPUB 3: the manifest item with properties="cover-image", no meta cover',
      () {
        final m = coverOf(
          coverEpub(
            'v3',
            oneItem: item('img-a', 'one.png', 'image/png'),
            twoItem: item(
              'img-b',
              'two.gif',
              'image/gif',
              props: 'cover-image',
            ),
          ),
        );
        expectGif(m);
      },
    );
    test('EPUB 2: <meta name="cover"> names the item by id, no cover-image property', () {
      final m = coverOf(
        coverEpub(
          'v2',
          version: '2.0',
          meta: '<meta name="cover" content="img-b"/>',
          oneItem: item('img-a', 'one.png', 'image/png'),
          twoItem: item('img-b', 'two.gif', 'image/gif'),
        ),
      );
      expectGif(m);
    });
    test('both present and naming different images: cover-image wins', () {
      final m = coverOf(
        coverEpub(
          'both',
          meta: '<meta name="cover" content="img-b"/>',
          oneItem: item('img-a', 'one.png', 'image/png', props: 'cover-image'),
          twoItem: item('img-b', 'two.gif', 'image/gif'),
        ),
      );
      expectPng(m);
    });
    test('the same two images with the roles swapped: the order is not the manifest order', () {
      final m = coverOf(
        coverEpub(
          'both-swapped',
          meta: '<meta name="cover" content="img-a"/>',
          oneItem: item('img-a', 'one.png', 'image/png'),
          twoItem: item('img-b', 'two.gif', 'image/gif', props: 'cover-image'),
        ),
      );
      expectGif(m);
    });
    test('neither: an image item whose id says "cover" is the cover', () {
      final m = coverOf(
        coverEpub(
          'heuristic-id',
          oneItem: item('img-a', 'one.png', 'image/png'),
          twoItem: item('cover-art', 'two.gif', 'image/gif'),
        ),
      );
      expectGif(m);
    });
    test('neither: an image item whose path says "cover" is the cover', () {
      // the item with no hint comes first, so the pick is not simply "first image"
      final m = coverOf(
        scratch(
          'cover/heuristic-path.epub',
          zipBytes(
            {
              'mimetype': 'application/epub+zip'.codeUnits,
              'META-INF/container.xml':
                  '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                          '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'
                      .codeUnits,
              'OEBPS/content.opf':
                  ('<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
                          '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">x</dc:identifier><dc:title>Covers</dc:title>'
                          '<dc:language>en</dc:language></metadata><manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/>'
                          '${item('img-a', 'one.png', 'image/png')}${item('img-b', 'images/front-cover.gif', 'image/gif')}</manifest>'
                          '<spine><itemref idref="c"/></spine></package>')
                      .codeUnits,
              'OEBPS/c.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c</title></head><body><p>Hi</p></body></html>'
                  .codeUnits,
              'OEBPS/one.png': png,
              'OEBPS/images/front-cover.gif': gif,
            },
            stored: {'mimetype'},
          ),
        ),
      );
      expectGif(m);
    });
    test('neither, and no image says "cover": there is no cover', () {
      final m = coverOf(
        coverEpub(
          'none',
          oneItem: item('img-a', 'one.png', 'image/png'),
          twoItem: item('img-b', 'two.gif', 'image/gif'),
        ),
      );
      expect(m.cover, isNull);
      expect(m.coverMediaType, isNull);
    });
  });

  group('TXT: the Title:/Author:/Language: header scan (first 300 lines)', () {
    const body =
        'First paragraph of the synthetic body. It has a few words in it.\n\nSecond paragraph, also short.\n';
    test('reads title, author and language from the top of the file', () {
      final text =
          'Title: A Synthetic Title\nAuthor: Some Author\nLanguage: English\n\n$body';
      final r = imp(scratch('headers/synthetic.txt', utf8.encode(text)));
      expect(r.format, BookFormat.txt);
      expect(r.metadata.title, 'A Synthetic Title');
      expect(r.metadata.authors, ['Some Author']);
      expect(r.metadata.language, 'en');
      expectValidEpub(r.readablePath);
    });
    test('a header after line 300 is not read', () {
      final filler = List.generate(310, (i) => 'Filler line $i.').join('\n');
      final text =
          '$filler\n\nTitle: Too Late\nAuthor: Nobody\nLanguage: English\n\n$body';
      final r = imp(scratch('headers/late.txt', utf8.encode(text)));
      expect(r.metadata.title, 'late');
      expect(r.metadata.authors, <String>[]);
      expect(r.metadata.language, isNull);
    });
  });

  group('conversion is deterministic (same bytes in, same EPUB out)', () {
    for (final MapEntry(key: format, value: rel) in onePerFormat.entries) {
      if (const {
        BookFormat.epub,
        BookFormat.pdf,
        BookFormat.cbz,
      }.contains(format)) {
        continue;
      }
      test(rel, () {
        final a = imp(fixture(rel), out: 'det-a'),
            b = imp(fixture(rel), out: 'det-b');
        expect(
          File(b.readablePath).readAsBytesSync(),
          File(a.readablePath).readAsBytesSync(),
        );
      });
    }
  });

  test('re-importing overwrites the output in place (no stale .part left)', () {
    final dir = outDir('reimport');
    final a = prepareImportSync(fixture('fb2/pride.fb2'), outDir: dir);
    final b = prepareImportSync(fixture('fb2/pride.fb2'), outDir: dir);
    expect(b.readablePath, a.readablePath);
    expect(File('${a.readablePath}.part').existsSync(), isFalse);
    expect(
      Uint8List.fromList(File(a.readablePath).readAsBytesSync()),
      isNotEmpty,
    );
  });
}
