// Builds test/fixtures/ for lib/formats from public-domain books, with the
// Project Gutenberg header, footer and name stripped from every fixture.
//
//   fvm dart run test/fixtures/make_fixtures.dart [corpusDir]
//
// Run it from the repository root. corpusDir is the Arcana test corpus of
// Project Gutenberg downloads, which is never committed; it defaults to
// $ARCANA_CORPUS, then the path in main. Every fixture is generated, none is
// copied:
//   - text: the lines between the PG START and END markers, cut and encoded;
//   - PalmDOC and FB2: containers written here around that text;
//   - the PG #11 EPUB with the PG sections removed outright (an EPUB has no
//     byte offsets to keep);
//   - the PG #11 MOBI 7 and KF8 scrubbed in place at the same length, so every
//     byte offset those formats rely on still holds;
//   - PDF and CBZ: synthetic.
// The run then checks its own output (verify) and exits non-zero if any check
// fails; only then does it write README.md. Re-running writes identical bytes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/formats/src/bin.dart';
import 'package:arcana_ebook_reader/formats/src/crc32.dart';
import 'package:arcana_ebook_reader/formats/src/file_source.dart';
import 'package:arcana_ebook_reader/formats/src/kf8.dart';
import 'package:arcana_ebook_reader/formats/src/mobi.dart';
import 'package:arcana_ebook_reader/formats/src/palmdoc.dart';
import 'package:arcana_ebook_reader/formats/src/pdb.dart';
import 'package:arcana_ebook_reader/formats/src/zip_reader.dart';
import 'package:arcana_ebook_reader/formats/src/zip_writer.dart';
import 'package:charset/charset.dart' as cs;

late final String corpus;
const outRoot = 'test/fixtures';

/// Every fixture must be under this many bytes.
const maxFixtureBytes = 300 * 1000;

/// The PG #11 EPUB's identifier was its gutenberg.org URL.
const aliceUid = 'urn:arcana-fixture:alice';

/// How many lines of Pride and Prejudice the UTF-8 and PalmDOC fixtures hold.
const prideLineCount = 1149;

/// One committed fixture: what it must import as, and its provenance for
/// README.md.
class Fixture {
  final String path;
  final BookFormat format;
  final String source, how;

  /// The `detected` id of a fixture the library must refuse as
  /// unsupportedFormat, instead of importing it.
  final String? refusedAs;

  const Fixture(
    this.path,
    this.format,
    this.source,
    this.how, {
    this.refusedAs,
  });
}

const _pride = 'PG #1342, corpus `txt/pg1342.txt`';
const _alice = 'PG #11, corpus';
const _mobiHow =
    'PG header, footer and name scrubbed in place at the same length; the changed text records recompressed';

const fixtures = <Fixture>[
  Fixture(
    'epub/alice.epub',
    BookFormat.epub,
    '$_alice `epub/pg11-images-3.epub`',
    'PG header element, licence document, Ebookmaker generator metas, CSS rules for the PG header and footer, '
        'and the OPF source removed; identifier replaced by `$aliceUid`; re-zipped',
  ),
  Fixture(
    'mobi7/alice.mobi',
    BookFormat.mobi7,
    '$_alice `mobi7/pg11-images.mobi`',
    _mobiHow,
  ),
  Fixture(
    'kf8/alice.azw3',
    BookFormat.kf8,
    '$_alice `kf8/pg11-images-kf8.mobi`',
    _mobiHow,
  ),
  Fixture(
    'txt/pride-utf8.txt',
    BookFormat.txt,
    _pride,
    'text between the PG markers, first 1,149 lines, UTF-8, CRLF',
  ),
  Fixture(
    'txt/pride-utf8-bom.txt',
    BookFormat.txt,
    _pride,
    'text between the PG markers, first 1,149 lines, UTF-8 with a BOM, LF',
  ),
  Fixture(
    'txt/pride-utf16le-bom.txt',
    BookFormat.txt,
    _pride,
    'text between the PG markers, first 500 lines, UTF-16LE with a BOM, CRLF',
  ),
  Fixture(
    'txt/pride-utf16be.txt',
    BookFormat.txt,
    _pride,
    'text between the PG markers, first 300 lines, UTF-16BE without a BOM, LF',
  ),
  Fixture(
    'palmdoc/pride-none.pdb',
    BookFormat.palmDoc,
    _pride,
    'the text of `txt/pride-utf8.txt` in a PalmDOC PDB, uncompressed',
  ),
  Fixture(
    'palmdoc/pride-lz77.pdb',
    BookFormat.palmDoc,
    _pride,
    'the text of `txt/pride-utf8.txt` in a PalmDOC PDB, LZ77',
  ),
  Fixture(
    'fb2/pride.fb2',
    BookFormat.fb2,
    _pride,
    'FictionBook written by the generator: Chapters I-III of the text between the PG markers, generated PNGs, '
        'publisher "Arcana Fixtures"',
  ),
  Fixture(
    'fb2zip/pride.fb2.zip',
    BookFormat.fb2Zip,
    _pride,
    '`fb2/pride.fb2` in a ZIP',
  ),
  Fixture(
    'fb2/pushkin-cp1251.fb2',
    BookFormat.fb2,
    'PG #5316, corpus `txt/pg5316.txt`',
    'FictionBook written by the generator from the text between the PG markers, windows-1251',
  ),
  Fixture(
    'txt/pushkin-cp1251.txt',
    BookFormat.txt,
    'PG #5316, corpus `derived/pg5316-cp1251.txt`',
    'the whole text between the PG markers, windows-1251, CRLF',
  ),
  Fixture(
    'txt/pushkin-koi8r.txt',
    BookFormat.txt,
    'PG #5316, corpus `derived/pg5316-koi8r.txt`',
    'the whole text between the PG markers, KOI8-R, CRLF',
  ),
  Fixture(
    'txt/rashomon-sjis.txt',
    BookFormat.txt,
    'PG #1982, corpus `derived/pg1982-sjis.txt`',
    'the whole text between the PG markers, Shift_JIS, CRLF',
  ),
  Fixture(
    'txt/rashomon-eucjp.txt',
    BookFormat.txt,
    'PG #1982, corpus `derived/pg1982-eucjp.txt`',
    'the whole text between the PG markers, EUC-JP, CRLF',
  ),
  Fixture(
    'txt/dumas-cp1252.txt',
    BookFormat.txt,
    'PG #21017, corpus `derived/pg21017-cp1252.txt`',
    'text between the PG markers, cut to 48 KB at a line end, windows-1252, CRLF',
  ),
  Fixture(
    'txt/xiyouji-gbk.txt',
    BookFormat.txt,
    'PG #23962, corpus `derived/pg23962-gbk.txt`',
    'text between the PG markers, cut to 48 KB at a line end, GBK, CRLF',
  ),
  Fixture(
    'txt/xiyouji-big5.txt',
    BookFormat.txt,
    'PG #23962, corpus `derived/pg23962-big5.txt`',
    'text between the PG markers, cut to 48 KB at a line end, Big5, CRLF; refused on import (Big5 is not decoded)',
    refusedAs: 'txt-big5',
  ),
  Fixture(
    'pdf/classic.pdf',
    BookFormat.pdf,
    'synthetic',
    'classic xref; PDFDocEncoding title with octal and paren escapes',
  ),
  Fixture(
    'pdf/utf16.pdf',
    BookFormat.pdf,
    'synthetic',
    'UTF-16BE hex strings for the title and author',
  ),
  Fixture(
    'pdf/incremental.pdf',
    BookFormat.pdf,
    'synthetic',
    '`pdf/classic.pdf` plus an incremental update with a newer Info',
  ),
  Fixture(
    'pdf/encrypted.pdf',
    BookFormat.pdf,
    'synthetic',
    'an /Encrypt dictionary, so the Info title is ciphertext',
  ),
  Fixture(
    'pdf/broken-xref.pdf',
    BookFormat.pdf,
    'synthetic',
    'startxref points into the header, so readers rebuild the table by scanning',
  ),
  Fixture(
    'pdf/xrefstream.pdf',
    BookFormat.pdf,
    'synthetic',
    'PDF 1.5: Info inside a compressed object stream, found through a predicted cross-reference stream',
  ),
  Fixture(
    'cbz/comic.cbz',
    BookFormat.cbz,
    'synthetic',
    'three solid-colour PNG pages, a `__MACOSX` entry and a ComicInfo.xml',
  ),
  Fixture(
    'cbz/plain.cbz',
    BookFormat.cbz,
    'synthetic',
    'two solid-colour PNG pages, no ComicInfo.xml',
  ),
];

void main(List<String> args) {
  corpus = args.isNotEmpty
      ? args.first
      : Platform.environment['ARCANA_CORPUS'] ??
            r'C:\Projects\MINE\arcana_test_corpus\katara';
  if (!Directory(corpus).existsSync()) {
    stderr.writeln('corpus folder not found: $corpus');
    exit(2);
  }
  final log = <String>[];

  // --- Alice (PG #11): the PG sections removed from the EPUB, and scrubbed
  // in place from the MOBI 7 and the KF8
  log.addAll(putAliceEpub('epub/alice.epub', 'epub/pg11-images-3.epub'));
  for (final (to, from) in const [
    ('mobi7/alice.mobi', 'mobi7/pg11-images.mobi'),
    ('kf8/alice.azw3', 'kf8/pg11-images-kf8.mobi'),
  ]) {
    final s = Scrub(to);
    put(to, scrubMobi(source(from), s));
    log.add(s.toString());
  }

  // --- the text between the PG markers, re-encoded files cut at a line end
  put('txt/rashomon-sjis.txt', bookBytes('derived/pg1982-sjis.txt'));
  put('txt/rashomon-eucjp.txt', bookBytes('derived/pg1982-eucjp.txt'));
  put('txt/pushkin-cp1251.txt', bookBytes('derived/pg5316-cp1251.txt'));
  put('txt/pushkin-koi8r.txt', bookBytes('derived/pg5316-koi8r.txt'));
  put(
    'txt/dumas-cp1252.txt',
    sliceAtNewline(bookBytes('derived/pg21017-cp1252.txt'), 48 << 10),
  );
  put(
    'txt/xiyouji-gbk.txt',
    sliceAtNewline(bookBytes('derived/pg23962-gbk.txt'), 48 << 10),
  );
  put(
    'txt/xiyouji-big5.txt',
    sliceAtNewline(bookBytes('derived/pg23962-big5.txt'), 48 << 10),
  );

  final prideLines = bookLines(
    const LineSplitter().convert(utf8.decode(read('txt/pg1342.txt'))),
    (l) => l,
    'txt/pg1342.txt',
  );
  final pride = prideLines.take(prideLineCount).join('\r\n');
  put('txt/pride-utf8.txt', utf8.encode(pride));
  put('txt/pride-utf8-bom.txt', [
    0xEF,
    0xBB,
    0xBF,
    ...utf8.encode(prideLines.take(prideLineCount).join('\n')),
  ]);
  put('txt/pride-utf16le-bom.txt', [
    0xFF,
    0xFE,
    ...utf16(prideLines.take(500).join('\r\n'), little: true),
  ]);
  put(
    'txt/pride-utf16be.txt',
    utf16(prideLines.take(300).join('\n'), little: false),
  );

  // --- PalmDOC (PDB TEXtREAd), uncompressed and LZ77
  final prideBytes = utf8.encode(pride);
  put(
    'palmdoc/pride-none.pdb',
    palmDoc('Pride_and_Prejudice', prideBytes, compress: false),
  );
  put(
    'palmdoc/pride-lz77.pdb',
    palmDoc('Pride_and_Prejudice', prideBytes, compress: true),
  );

  // --- FB2 and FB2.ZIP
  final fb2 = prideFb2(prideLines);
  put('fb2/pride.fb2', utf8.encode(fb2));
  putZip('fb2zip/pride.fb2.zip', {'pride.fb2': utf8.encode(fb2)});
  put('fb2/pushkin-cp1251.fb2', pushkinFb2());

  // --- PDF
  writePdfs();

  // --- CBZ
  final red = png(24, 32, 200, 40, 40),
      green = png(24, 32, 40, 160, 60),
      blue = png(24, 32, 40, 60, 200);
  putZip('cbz/comic.cbz', {
    'Issue 1/p1.png': red,
    'Issue 1/p10.png': blue,
    'Issue 1/p2.png': green,
    '__MACOSX/Issue 1/._p1.png': [0, 5, 22, 7, 0, 2, 0, 0],
    'ComicInfo.xml': utf8.encode(comicInfo),
  });
  putZip('cbz/plain.cbz', {'002.png': green, '001.png': red});

  stdout.writeln('What the PG scrub changed:');
  for (final l in log) {
    stdout.writeln('  $l');
  }
  final problems = verify();
  if (problems.isNotEmpty) {
    stderr.writeln('Verification FAILED (${problems.length}):');
    for (final p in problems) {
      stderr.writeln('  $p');
    }
    exit(1);
  }
  writeReadme();
  stdout.writeln(
    '${fixtures.length} fixtures written under $outRoot and verified; README.md written',
  );
}

// ------------------------------------------------------------------ files

File source(String rel) => File(
  '$corpus${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}',
);

Uint8List read(String rel) => source(rel).readAsBytesSync();

File _out(String rel) {
  final f = File('$outRoot/$rel');
  f.parent.createSync(recursive: true);
  return f;
}

void put(String rel, List<int> bytes) => _out(rel).writeAsBytesSync(bytes);

/// Writes a ZIP with the library's writer, entries in map order. Images are
/// stored (already compressed), and so is `mimetype`; the rest is deflated.
void putZip(String rel, Map<String, List<int>> files) {
  final raf = _out(rel).openSync(mode: FileMode.write);
  try {
    final w = ZipWriter(raf);
    for (final e in files.entries) {
      w.add(
        e.key,
        e.value,
        compress:
            e.key != 'mimetype' &&
            !RegExp(r'\.(png|jpe?g|gif)$').hasMatch(e.key),
      );
    }
    w.finish();
  } finally {
    raf.closeSync();
  }
}

Uint8List sliceAtNewline(Uint8List b, int max) {
  if (b.length <= max) return b;
  var end = max;
  while (end > 0 && b[end - 1] != 0x0A) {
    end--;
  }
  return Uint8List.sublistView(b, 0, end);
}

List<int> utf16(String s, {required bool little}) {
  final out = <int>[];
  for (final u in s.codeUnits) {
    out.addAll(little ? [u & 0xFF, u >> 8] : [u >> 8, u & 0xFF]);
  }
  return out;
}

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ------------------------------------------------------- the PG name

const _name = 'gutenberg';
final _nameRe = RegExp(_name, caseSensitive: false);

/// Whether [b] spells "gutenberg", in any case, at [i]: one byte per letter
/// ([stride] 1), or UTF-16 with the zero byte first ([zero] 0, big-endian)
/// or second ([zero] 1, little-endian).
bool _nameAt(List<int> b, int i, int stride, int zero) {
  for (var k = 0; k < _name.length; k++) {
    final p = i + k * stride;
    if ((b[stride == 2 ? p + 1 - zero : p] | 0x20) != _name.codeUnitAt(k)) {
      return false;
    }
    if (stride == 2 && b[p + zero] != 0) return false;
  }
  return true;
}

/// Whether [b] names Gutenberg in ASCII (so UTF-8 and every ASCII-compatible
/// encoding) between [from] and [to].
bool names(List<int> b, [int from = 0, int? to]) {
  final end = (to ?? b.length) - _name.length;
  for (var i = from; i <= end; i++) {
    if (_nameAt(b, i, 1, 0)) return true;
  }
  return false;
}

/// [names], or "gutenberg" in UTF-16 of either byte order.
bool namesInAnyEncoding(List<int> b) {
  if (names(b)) return true;
  for (var i = 0; i + 2 * _name.length <= b.length; i++) {
    if (_nameAt(b, i, 2, 0) || _nameAt(b, i, 2, 1)) return true;
  }
  return false;
}

// ------------------------------------------------- text between markers

RegExp _markerLine(String which) => RegExp(
  '^\\s*\\*\\*\\*\\s*$which OF (THE|THIS) PROJECT GUTENBERG',
  caseSensitive: false,
);

/// The book's own lines: those strictly between the `*** START OF THE PROJECT
/// GUTENBERG EBOOK … ***` and `*** END OF … ***` lines, less any line that
/// still names Gutenberg (a closing "End of Project Gutenberg's …", say).
List<T> bookLines<T>(List<T> lines, String Function(T line) text, String what) {
  int find(String which, int from) {
    final re = _markerLine(which);
    for (var i = from; i < lines.length; i++) {
      if (re.hasMatch(text(lines[i]))) return i;
    }
    throw StateError(
      '$what has no "*** $which OF THE PROJECT GUTENBERG EBOOK" line',
    );
  }

  final start = find('START', 0), end = find('END', start + 1);
  return [
    for (final l in lines.sublist(start + 1, end))
      if (!_nameRe.hasMatch(text(l))) l,
  ];
}

/// [bookLines] over the raw bytes of a corpus text in any ASCII-compatible
/// encoding: lines end at LF (kept with their CRLF), and the markers are ASCII.
Uint8List bookBytes(String rel) {
  final b = read(rel);
  final lines = <Uint8List>[];
  var s = 0;
  for (var i = 0; i < b.length; i++) {
    if (b[i] == 0x0A) {
      lines.add(Uint8List.sublistView(b, s, i + 1));
      s = i + 1;
    }
  }
  if (s < b.length) lines.add(Uint8List.sublistView(b, s));
  final out = BytesBuilder(copy: false);
  for (final l in bookLines(lines, latin1.decode, rel)) {
    out.add(l);
  }
  return out.takeBytes();
}

// ---------------------------------------------------------- Alice EPUB

/// The PG #11 EPUB [from] with the Project Gutenberg matter removed outright,
/// written to [rel]: the `pg-header` element; the licence document (the
/// `pg-footer` element is its whole body) with its manifest item, spine
/// itemref, NCX navPoint and nav entry; every Ebookmaker generator meta; the
/// CSS rules that style the removed header and footer; the OPF's PG source;
/// and the gutenberg.org identifier, replaced by [aliceUid] in the OPF, the
/// NCX and the nav. Every other entry keeps its bytes. Returns the log.
List<String> putAliceEpub(String rel, String from) {
  final log = <String>[];
  final files = <String, Uint8List>{};
  final fs = FileSource.open(source(from));
  try {
    final zip = ZipReader.open(fs);
    for (final e in zip.entries) {
      if (!e.isDirectory) files[e.name] = zip.read(e, maxBytes: 16 << 20);
    }
  } finally {
    fs.close();
  }
  Never fail(String why) => throw StateError('$rel: $why');
  final text = <String, String>{};
  String textOf(String name) =>
      text[name] ??= utf8.decode(files[name] ?? fail('no entry $name'));
  String cut(String s, RegExp re, String what, {int? count}) {
    final found = re.allMatches(s).length;
    if (count != null ? found != count : found == 0) {
      fail('expected ${count ?? 'at least one'} $what, found $found');
    }
    return s.replaceAll(re, '');
  }

  final opfPath =
      RegExp(r'full-path="([^"]+)"')
          .firstMatch(textOf('META-INF/container.xml'))
          ?.group(1) ??
      fail('no OPF');
  final dir = opfPath.contains('/')
      ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1)
      : '';
  var opf = textOf(opfPath);
  final items = [
    for (final m in RegExp(r'<item\b[^>]*/>').allMatches(opf))
      (
        href: RegExp(r'\bhref="([^"]+)"').firstMatch(m.group(0)!)!.group(1)!,
        type: RegExp(r'\bmedia-type="([^"]+)"')
            .firstMatch(m.group(0)!)!
            .group(1)!,
        props:
            RegExp(r'\bproperties="([^"]+)"')
                .firstMatch(m.group(0)!)
                ?.group(1) ??
            '',
      ),
  ];
  final docs = [
    for (final i in items)
      if (i.type == 'application/xhtml+xml') '$dir${i.href}',
  ];
  final ncxPath =
      dir + items.singleWhere((i) => i.type == 'application/x-dtbncx+xml').href;
  final navPath =
      dir + items.singleWhere((i) => i.props.split(' ').contains('nav')).href;
  if ([...docs, ncxPath].any((p) => p.substring(dir.length).contains('/'))) {
    fail('documents outside the OPF folder are not handled');
  }

  // The PG header element.
  final header = RegExp(
    r'<header\b[^>]*\bid="pg-header"[^>]*>[\s\S]*?</header>',
  );
  final headerDocs = [
    for (final d in docs)
      if (header.hasMatch(textOf(d))) d,
  ];
  if (headerDocs.length != 1) {
    fail('expected one pg-header element, found ${headerDocs.length}');
  }
  final headerBytes = utf8
      .encode(header.firstMatch(textOf(headerDocs.single))!.group(0)!)
      .length;
  text[headerDocs.single] = cut(
    textOf(headerDocs.single),
    header,
    'pg-header element',
    count: 1,
  );
  log.add(
    '$rel: removed the pg-header element from ${headerDocs.single} ($headerBytes bytes)',
  );

  // The licence document: the pg-footer element is its whole body.
  final footer = RegExp(
    r'<footer\b[^>]*\bid="pg-footer"[^>]*>[\s\S]*?</footer>',
  );
  final footerDocs = [
    for (final d in docs)
      if (footer.hasMatch(textOf(d))) d,
  ];
  if (footerDocs.length != 1) {
    fail('expected one pg-footer element, found ${footerDocs.length}');
  }
  final licence = footerDocs.single,
      licenceHref = licence.substring(dir.length);
  if (!RegExp(r'<body\b[^>]*>\s*</body>')
      .hasMatch(textOf(licence).replaceAll(footer, ''))) {
    fail('$licence holds more than the PG footer');
  }
  files.remove(licence);
  text.remove(licence);

  // OPF: the identifier, the PG source, and the licence document's item.
  String? oldUid;
  opf = opf.replaceAllMapped(
    RegExp(r'(<dc:identifier\b[^>]*>)([^<]*)(</dc:identifier>)'),
    (m) {
      if (!_nameRe.hasMatch(m.group(2)!)) return m.group(0)!;
      oldUid = m.group(2);
      return '${m.group(1)}$aliceUid${m.group(3)}';
    },
  );
  final uid = oldUid ?? fail('no gutenberg.org identifier in the OPF');
  final dcPg = RegExp(
    r'\n[ \t]*<dc:(source|publisher|contributor)\b[^>]*>[^<]*gutenberg[^<]*</dc:\1>',
    caseSensitive: false,
  );
  final dcRemoved = dcPg
      .allMatches(opf)
      .map((m) => 'dc:${m.group(1)}')
      .toList();
  opf = cut(opf, dcPg, 'PG dc: element');
  final item =
      RegExp(
        '(\\n[ \\t]*<!--[^>]*-->)?\\n[ \\t]*<item\\b[^>]*\\bhref="${RegExp.escape(licenceHref)}"[^>]*/>',
      ).firstMatch(opf) ??
      fail('no manifest item for $licenceHref');
  final itemId = RegExp(r'\bid="([^"]+)"')
      .firstMatch(item.group(0)!)!
      .group(1)!;
  opf = opf.replaceFirst(item.group(0)!, '');
  opf = cut(
    opf,
    RegExp(
      '\\n[ \\t]*<itemref\\b[^>]*\\bidref="${RegExp.escape(itemId)}"[^>]*/>',
    ),
    'spine itemref',
    count: 1,
  );
  text[opfPath] = opf;
  log.add(
    '$rel: identifier $uid -> $aliceUid; removed ${dcRemoved.join(', ')}',
  );

  // NCX and nav: the uid, and the entries for the licence document.
  final ncxUid = 'content="$uid"';
  if (!textOf(ncxPath).contains(ncxUid)) fail('the NCX dtb:uid is not $uid');
  text[ncxPath] = textOf(ncxPath).replaceAll(ncxUid, 'content="$aliceUid"');
  text[navPath] = textOf(navPath).replaceAll(ncxUid, 'content="$aliceUid"');
  final navPoint = RegExp(
    '\\n[ \\t]*<navPoint\\b[^>]*>(?:(?!<navPoint\\b)[\\s\\S])*?'
    '\\bsrc="${RegExp.escape(licenceHref)}(?:#[^"]*)?"[\\s\\S]*?</navPoint>',
  );
  for (final m in navPoint.allMatches(textOf(ncxPath))) {
    if ('<navPoint'.allMatches(m.group(0)!).length != 1) {
      fail('a navPoint for $licenceHref has children');
    }
  }
  final navPoints = navPoint.allMatches(textOf(ncxPath)).length;
  text[ncxPath] = cut(
    textOf(ncxPath),
    navPoint,
    'NCX navPoint for $licenceHref',
  );
  final navLi = RegExp(
    '\\n[ \\t]*<li>\\s*<a\\b[^>]*\\bhref="${RegExp.escape(licenceHref)}(?:#[^"]*)?"[^>]*>[^<]*</a>\\s*</li>',
  );
  final navLis = navLi.allMatches(textOf(navPath)).length;
  text[navPath] = cut(textOf(navPath), navLi, 'nav entry for $licenceHref');
  log.add(
    '$rel: dropped $licence (the PG footer was its whole body) with its manifest item, spine itemref, '
    '$navPoints NCX navPoint and $navLis nav entry',
  );

  // Every "generator: Ebookmaker … by Project Gutenberg" meta, in the
  // documents (meta name="generator") and the NCX and nav (dtb:generator).
  final generator = RegExp(
    r'\n?[ \t]*<meta\s+name="(?:dtb:)?generator"\s+content="[^"]*gutenberg[^"]*"\s*/>',
    caseSensitive: false,
  );
  var metas = 0;
  for (final name in {...docs.where(files.containsKey), ncxPath, navPath}) {
    metas += generator.allMatches(textOf(name)).length;
    text[name] = textOf(name).replaceAll(generator, '');
  }
  if (metas == 0) fail('no generator metas found');
  log.add('$rel: removed $metas Ebookmaker generator metas');

  // CSS rules that style the removed PG header and footer.
  for (final name in files.keys.where((n) => n.endsWith('.css')).toList()) {
    final css = textOf(name);
    if (!RegExp(
      '#pg-header|#pg-footer|$_name',
      caseSensitive: false,
    ).hasMatch(css)) {
      continue;
    }
    final (kept, dropped) = dropCssRules(
      css,
      (sel) => RegExp(
        '#pg-header|#pg-footer|$_name',
        caseSensitive: false,
      ).hasMatch(sel),
    );
    text[name] = kept;
    log.add(
      '$rel: removed $dropped CSS rules for the PG header and footer from $name',
    );
  }

  for (final MapEntry(:key, :value) in text.entries) {
    final b = utf8.encode(value);
    if (!sameBytes(b, files[key]!)) files[key] = b;
  }
  for (final MapEntry(:key, :value) in files.entries) {
    if (namesInAnyEncoding(value)) fail('$key still names Gutenberg');
    if (latin1.decode(value).contains(licenceHref)) {
      fail('$key still refers to $licenceHref');
    }
  }
  putZip(rel, files);
  return log;
}

/// [css] without the rules whose selector [drop] matches, and how many went.
/// Only flat rule lists: a nested block (an @media) throws.
(String, int) dropCssRules(String css, bool Function(String selector) drop) {
  final out = StringBuffer();
  var i = 0, dropped = 0;
  while (true) {
    final open = css.indexOf('{', i);
    if (open < 0) break;
    final close = css.indexOf('}', open);
    final nested = css.indexOf('{', open + 1);
    if (close < 0 || (nested >= 0 && nested < close)) {
      throw StateError('nested or unclosed CSS block at $open');
    }
    if (drop(css.substring(i, open))) {
      dropped++;
    } else {
      out.write(css.substring(i, close + 1));
    }
    i = close + 1;
  }
  out.write(css.substring(i));
  final s = out.toString();
  return (
    css.startsWith('\n') ? s : s.replaceFirst(RegExp(r'^\n+'), ''),
    dropped,
  );
}

// ------------------------------------------- Alice MOBI 7 and KF8 scrub

/// What the scrub changed in one MOBI/KF8 file, for the run's log. Byte
/// counts are the bytes whose value changed.
class Scrub {
  final String fixture;
  int headerBytes = 0,
      footerBytes = 0,
      textNodes = 0,
      textNodeBytes = 0,
      attributes = 0,
      attributeBytes = 0;
  int cssBytes = 0,
      labels = 0,
      labelBytes = 0,
      exthDropped = 0,
      recompressed = 0,
      textRecords = 0;

  Scrub(this.fixture);

  @override
  String toString() =>
      '$fixture: PG header $headerBytes bytes blanked; PG footer $footerBytes bytes blanked; '
      '$textNodes other text nodes ($textNodeBytes bytes) blanked; $attributes attribute values ($attributeBytes bytes) replaced; '
      '$cssBytes CSS bytes replaced; $labels index labels ($labelBytes bytes) blanked; $exthDropped EXTH records dropped; '
      '$recompressed of $textRecords text records recompressed';
}

/// A PDB taken apart, to be put back together with some records changed:
/// the header, each record's attributes and unique id, and the gap after the
/// record table keep their bytes; the record offsets are rebuilt.
class PdbParts {
  final Uint8List head;
  final List<Uint8List> ids;
  final Uint8List gap;
  final List<Uint8List> records;

  PdbParts._(this.head, this.ids, this.gap, this.records);

  factory PdbParts.parse(Uint8List f) {
    final d = ByteData.sublistView(f);
    final n = d.getUint16(76);
    final offsets = [
      for (var i = 0; i < n; i++) d.getUint32(78 + i * 8),
      f.length,
    ];
    return PdbParts._(
      Uint8List.fromList(f.sublist(0, 78)),
      [
        for (var i = 0; i < n; i++)
          Uint8List.fromList(f.sublist(82 + i * 8, 86 + i * 8)),
      ],
      Uint8List.fromList(f.sublist(78 + n * 8, offsets[0])),
      [
        for (var i = 0; i < n; i++)
          Uint8List.fromList(f.sublist(offsets[i], offsets[i + 1])),
      ],
    );
  }

  Uint8List get bytes {
    final out = BytesBuilder(copy: false)..add(head);
    var off = 78 + records.length * 8 + gap.length;
    for (var i = 0; i < records.length; i++) {
      out
        ..add(be32(off))
        ..add(ids[i]);
      off += records[i].length;
    }
    out.add(gap);
    for (final r in records) {
      out.add(r);
    }
    return out.takeBytes();
  }
}

/// The PG #11 MOBI 7 or KF8 [src] with the Project Gutenberg header, footer
/// and name scrubbed in place. For each MOBI header (both halves of a joint
/// MOBI 7 + KF8 file): every text record is decompressed (its trailing
/// entries kept), scrubbed at the same length, and, where it changed,
/// recompressed to the same decoded size, so record boundaries, trailing
/// entries, filepos targets, FDST flows, skeleton and fragment offsets and
/// index offsets all still hold. Index labels (CNCX) that name Gutenberg are
/// blanked at the same length, and EXTH records that name it are dropped.
Uint8List scrubMobi(File src, Scrub log) {
  final pdb = PdbParts.parse(src.readAsBytesSync());
  final fs = FileSource.open(src);
  try {
    final book = MobiFile.open(PdbFile.open(fs));
    final kf8 = book.kf8;
    for (final h in [
      book.mobi,
      if (kf8 != null && !identical(kf8, book.mobi)) kf8,
    ]) {
      final isKf8 = identical(h, kf8);
      _scrubText(pdb, h, log, isKf8 ? Kf8Book(book) : null);
      // MOBI 7 headers end before the KF8 index fields, so only the NCX is read there.
      _scrubLabels(
        pdb,
        h,
        isKf8
            ? [h.ncxIndex, h.skelIndex, h.fragIndex, h.guideIndex]
            : [h.ncxIndex],
        log,
      );
      pdb.records[h.recordBase] = _dropExth(pdb.records[h.recordBase], h, log);
    }
  } finally {
    fs.close();
  }
  return pdb.bytes;
}

/// (end of the compressed text, length of a multibyte overlap) of one text
/// record, whose trailing entries [flags] lists. Entries stack from the end;
/// the multibyte one (bit 0) sits right after the text. As
/// MobiFile._stripTrailing reads them.
(int, int) _trailing(Uint8List rec, int flags) {
  var end = rec.length;
  for (var bit = 15; bit >= 1; bit--) {
    if (flags & (1 << bit) != 0) {
      end -= varLenFromEnd(Uint8List.sublistView(rec, 0, end));
    }
  }
  if (flags & 1 == 0) return (end, 0);
  final size = (rec[end - 1] & 3) + 1;
  return (end - size, size - 1);
}

void _scrubText(PdbParts pdb, MobiHeader h, Scrub log, Kf8Book? kf8) {
  if (h.compression != 1 && h.compression != 2) {
    throw StateError('${log.fixture}: text compression ${h.compression}');
  }
  final bodies = <Uint8List>[],
      texts = <Uint8List>[],
      tails = <Uint8List>[],
      overlaps = <int>[];
  for (var i = 1; i <= h.textRecordCount; i++) {
    final rec = pdb.records[h.recordBase + i];
    final (end, overlap) = _trailing(rec, h.trailingFlags);
    final body = Uint8List.sublistView(rec, 0, end);
    bodies.add(body);
    texts.add(h.compression == 2 ? palmDocDecompress(body) : body);
    tails.add(Uint8List.fromList(rec.sublist(end)));
    overlaps.add(overlap);
  }
  final all = BytesBuilder();
  for (final t in texts) {
    all.add(t);
  }
  final text = all.takeBytes();
  final original = Uint8List.fromList(text);

  // A multibyte trailing entry repeats the next record's first bytes (the
  // rest of a character cut at the record boundary).
  var at = 0;
  for (var i = 0; i < texts.length; i++) {
    at += texts[i].length;
    for (var k = 0; k < overlaps[i]; k++) {
      if (at + k >= text.length || tails[i][k] != text[at + k]) {
        throw StateError(
          '${log.fixture}: text record ${h.recordBase + i + 1} has a multibyte entry that is not the next record\'s start',
        );
      }
    }
  }

  if (kf8 == null) {
    // MOBI 7: one HTML stream. The PG footer runs to the guide's "toc"
    // reference (calibre's Table of Contents), or to the end of the text.
    _scrubMarkup(
      text,
      0,
      text.length,
      log,
      footerEnd: (start) => _guideToc(text, start) ?? text.length,
    );
  } else {
    // KF8: flow 0 is the HTML, each part a skeleton followed by its
    // fragments. calibre splits a long PG footer into several parts and gives
    // each its own copy of the pg-footer element, so the footer runs to the
    // end of the last part that holds one. Flows 1+ are CSS (and SVG).
    if (!sameBytes(kf8.raw, original)) {
      throw StateError('${log.fixture}: the KF8 text read two ways differs');
    }
    final (from, to) = kf8.flows.first;
    _scrubMarkup(
      text,
      from,
      to,
      log,
      footerEnd: (start) {
        var last = start;
        for (final m in _pgFooter.allMatches(
          latin1.decode(Uint8List.sublistView(text, from, to)),
        )) {
          if (from + m.start > last) last = from + m.start;
        }
        for (final s in kf8.sections) {
          if (s.skelOffset <= last && last < s.skelOffset + s.length) {
            return s.skelOffset + s.length;
          }
        }
        return to;
      },
    );
    for (final (s, e) in kf8.flows.skip(1)) {
      var i = s;
      while (i < e &&
          (text[i] == 0x20 ||
              text[i] == 0x0A ||
              text[i] == 0x0D ||
              text[i] == 0x09)) {
        i++;
      }
      if (i < e && text[i] == 0x3C) {
        _scrubMarkup(text, s, e, log);
      } else {
        log.cssBytes += _fill(text, s, e);
      }
    }
  }

  at = 0;
  for (var i = 0; i < texts.length; i++) {
    final n = texts[i].length;
    final t = Uint8List.sublistView(text, at, at + n);
    final changed = !sameBytes(t, Uint8List.sublistView(original, at, at + n));
    at += n;
    var body = bodies[i];
    if (changed && h.compression == 2) {
      body = palmDocCompress(t);
      if (!sameBytes(palmDocDecompress(body), t)) {
        throw StateError('${log.fixture}: PalmDOC round trip failed');
      }
      log.recompressed++;
    } else if (changed) {
      body = t;
    }
    final tail = tails[i];
    for (var k = 0; k < overlaps[i]; k++) {
      tail[k] = text[at + k];
    }
    pdb.records[h.recordBase + i + 1] =
        (BytesBuilder(copy: false)
              ..add(body)
              ..add(tail))
            .takeBytes();
  }
  log.textRecords += texts.length;
}

/// The filepos of a MOBI 7 guide `<reference type="toc">` past [after].
int? _guideToc(Uint8List text, int after) {
  final view = latin1.decode(text);
  for (final m in RegExp(
    r'<reference\b[^>]*>',
    caseSensitive: false,
  ).allMatches(view)) {
    final tag = m.group(0)!;
    if (!RegExp(
      r'''\btype\s*=\s*["']?toc\b''',
      caseSensitive: false,
    ).hasMatch(tag)) {
      continue;
    }
    final pos = RegExp(
      r'''\bfilepos\s*=\s*["']?0*(\d+)''',
      caseSensitive: false,
    ).firstMatch(tag);
    if (pos != null && int.parse(pos.group(1)!) > after) {
      return int.parse(pos.group(1)!);
    }
  }
  return null;
}

/// The markup in [from, to) as (start, end, isTag) runs: tags (with
/// comments, processing instructions and CDATA) and the text between them.
List<(int, int, bool)> markupTokens(Uint8List b, int from, int to) {
  final out = <(int, int, bool)>[];
  var i = from;
  while (i < to) {
    if (b[i] != 0x3C) {
      var j = i;
      while (j < to && b[j] != 0x3C) {
        j++;
      }
      out.add((i, j, false));
      i = j;
      continue;
    }
    final end = _tagEnd(b, i, to);
    out.add((i, end, true));
    i = end;
  }
  return out;
}

int _tagEnd(Uint8List b, int i, int to) {
  for (final (open, close) in const [
    ('<!--', '-->'),
    ('<![CDATA[', ']]>'),
    ('<?', '?>'),
  ]) {
    if (hasPrefix(b, ascii.encode(open), i)) {
      final e = indexOfBytes(
        b,
        ascii.encode(close),
        from: i + open.length,
        limit: to,
      );
      return e < 0 ? to : e + close.length;
    }
  }
  var quote = 0;
  var afterEquals = false;
  for (var j = i + 1; j < to; j++) {
    final c = b[j];
    if (quote != 0) {
      if (c == quote) quote = 0;
      continue;
    }
    if ((c == 0x22 || c == 0x27) && afterEquals) {
      quote = c;
      continue;
    }
    if (c == 0x3E) return j + 1;
    if (c != 0x20 && c != 0x09 && c != 0x0A && c != 0x0D) {
      afterEquals = c == 0x3D;
    }
  }
  return to;
}

/// Spaces over [s, e) of [b]; returns how many bytes changed.
int _blank(Uint8List b, int s, int e) {
  var n = 0;
  for (var i = s; i < e; i++) {
    if (b[i] != 0x20) {
      b[i] = 0x20;
      n++;
    }
  }
  return n;
}

/// Every "gutenberg" in [s, e) of [b] replaced by as many x's, so an id, a
/// class or a CSS selector stays a valid identifier and matches its
/// counterpart; returns how many bytes changed.
int _fill(Uint8List b, int s, int e) {
  var n = 0;
  for (var i = s; i + _name.length <= e; i++) {
    if (!_nameAt(b, i, 1, 0)) continue;
    for (var k = 0; k < _name.length; k++) {
      b[i + k] = 0x78;
    }
    n += _name.length;
  }
  return n;
}

/// Scrubs the markup in [from, to) of [b] in place, at the same length.
///
/// With [footerEnd] (the book's main HTML), the PG header (from the
/// `pg-header` element, or else the first text that names Gutenberg, to the
/// end of the START marker) and the PG footer (from the `pg-footer` element,
/// or else the END marker, to [footerEnd]) have every text byte turned into a
/// space; their tags stay, so the markup stays well-formed. Everywhere, a
/// text node that names Gutenberg is blanked and a tag is passed through
/// [_scrubTag].
void _scrubMarkup(
  Uint8List b,
  int from,
  int to,
  Scrub log, {
  int Function(int footerStart)? footerEnd,
}) {
  final tokens = markupTokens(b, from, to);
  final regions = <(int, int)>[];
  if (footerEnd != null) {
    final view = latin1.decode(Uint8List.sublistView(b, from, to));
    (int, int, bool) textAt(String which) {
      final m =
          RegExp(
            '\\*\\*\\*\\s*$which OF (THE|THIS) PROJECT GUTENBERG',
            caseSensitive: false,
          ).firstMatch(view) ??
          (throw StateError(
            '${log.fixture}: no "*** $which OF THE PROJECT GUTENBERG" marker',
          ));
      final p = from + m.start;
      return tokens.firstWhere(
        (t) => !t.$3 && t.$1 <= p && p < t.$2,
        orElse: () => throw StateError(
          '${log.fixture}: the $which marker is not in a text node',
        ),
      );
    }

    int? element(String tag, String id) {
      final m = RegExp(
        '<$tag\\b[^>]*\\bid\\s*=\\s*["\']$id["\']',
        caseSensitive: false,
      ).firstMatch(view);
      return m == null ? null : from + m.start;
    }

    final start = textAt('START'), end = textAt('END');
    final header = element('header', 'pg-header');
    final headerStart = header != null && header < start.$1
        ? header
        : tokens
              .firstWhere(
                (t) => !t.$3 && t.$1 < start.$1 && names(b, t.$1, t.$2),
                orElse: () => start,
              )
              .$1;
    final footer = element('footer', 'pg-footer');
    final footerStart = footer != null && footer > start.$2 && footer <= end.$1
        ? footer
        : end.$1;
    regions
      ..add((headerStart, start.$2))
      ..add((footerStart, footerEnd(footerStart)));
  }
  for (final (s, e, tag) in tokens) {
    if (tag) {
      _scrubTag(b, s, e, log);
      continue;
    }
    for (var r = 0; r < regions.length; r++) {
      final (rs, re) = regions[r];
      final a = s > rs ? s : rs, z = e < re ? e : re;
      if (a >= z) continue;
      final n = _blank(b, a, z);
      if (r == 0) {
        log.headerBytes += n;
      } else {
        log.footerBytes += n;
      }
    }
    if (names(b, s, e)) {
      log.textNodes++;
      log.textNodeBytes += _blank(b, s, e);
    }
  }
}

final _pgFooter = RegExp(
  r'''<footer\b[^>]*\bid\s*=\s*["']pg-footer["']''',
  caseSensitive: false,
);
final _attr = RegExp(
  r'''([A-Za-z_:][-\w:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
);
final _scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');

/// Every attribute value in the tag [s, e) that names Gutenberg, rewritten at
/// the same length: in an identifier (id, class, name, an in-book href) each
/// "gutenberg" becomes x's, so it still matches its CSS selector and links;
/// an external href becomes a link into the reserved `example.invalid`
/// domain (RFC 2606), so the book's link checks still see a URL; any other
/// value (a generator meta's content, say) is blanked to spaces.
void _scrubTag(Uint8List b, int s, int e, Scrub log) {
  if (!names(b, s, e)) return;
  final tag = latin1.decode(Uint8List.sublistView(b, s, e));
  for (final m in _attr.allMatches(tag)) {
    final value = m.group(2) ?? m.group(3) ?? m.group(4)!;
    if (!_nameRe.hasMatch(value)) continue;
    final vEnd = s + m.end - (m.group(4) == null ? 1 : 0),
        vStart = vEnd - value.length;
    final attr = m.group(1)!.toLowerCase().split(':').last;
    final int n;
    if (const {'id', 'class', 'name', 'for', 'headers', 'aid'}.contains(attr) ||
        (attr == 'href' && !_scheme.hasMatch(value))) {
      n = _fill(b, vStart, vEnd);
    } else if (attr == 'href') {
      const neutral = 'https://example.invalid/';
      if (value.length < neutral.length) {
        throw StateError(
          '${log.fixture}: href "$value" is too short to neutralise',
        );
      }
      final url = ascii.encode(neutral.padRight(value.length, 'x'));
      var changed = 0;
      for (var k = 0; k < url.length; k++) {
        if (b[vStart + k] != url[k]) changed++;
        b[vStart + k] = url[k];
      }
      n = changed;
    } else if (attr == 'src') {
      throw StateError('${log.fixture}: a src names Gutenberg: $value');
    } else {
      n = _blank(b, vStart, vEnd);
    }
    log.attributes++;
    log.attributeBytes += n;
  }
  if (names(b, s, e)) {
    throw StateError(
      '${log.fixture}: a tag still names Gutenberg: ${latin1.decode(b.sublist(s, e))}',
    );
  }
}

/// Blanks, at the same length, every CNCX string (TOC labels and the like)
/// of the indexes at [indexes] (record numbers relative to [h]) that names
/// Gutenberg. The CNCX records follow an index's entry records.
void _scrubLabels(PdbParts pdb, MobiHeader h, List<int> indexes, Scrub log) {
  for (final rel in indexes) {
    if (rel == none32) continue;
    final at = h.recordBase + rel;
    if (at >= pdb.records.length) continue;
    final r0 = pdb.records[at];
    if (r0.length < 56 || String.fromCharCodes(r0, 0, 4) != 'INDX') continue;
    final d = ByteData.sublistView(r0);
    final entryRecords = d.getUint32(24), cncxRecords = d.getUint32(52);
    for (var i = 0; i < cncxRecords; i++) {
      final rec = pdb.records[at + entryRecords + 1 + i];
      var pos = 0;
      while (pos < rec.length) {
        final v = varLenForward(rec, pos);
        if (v.length == 0 || pos + v.length + v.value > rec.length) break;
        final s = pos + v.length, e = s + v.value;
        if (names(rec, s, e)) {
          log.labels++;
          log.labelBytes += _blank(rec, s, e);
        }
        pos = e;
      }
    }
  }
}

/// Record 0 of [h] without the EXTH records whose value names Gutenberg:
/// the EXTH length and count, its padding and the full-name offset are
/// rewritten. Unchanged when none does.
Uint8List _dropExth(Uint8List rec, MobiHeader h, Scrub log) {
  if (h.exthFlags & 0x40 == 0) return rec;
  final e = 16 + h.headerLength;
  if (String.fromCharCodes(rec, e, e + 4) != 'EXTH') return rec;
  final d = ByteData.sublistView(rec);
  final count = d.getUint32(e + 8);
  final kept = BytesBuilder(copy: false);
  var keptCount = 0, p = e + 12;
  for (var i = 0; i < count; i++) {
    final len = d.getUint32(p + 4);
    final entry = Uint8List.sublistView(rec, p, p + len);
    if (names(entry, 8)) {
      log.exthDropped++;
    } else {
      kept.add(entry);
      keptCount++;
    }
    p += len;
  }
  if (keptCount == count) return rec;
  final nameOffset = d.getUint32(84);
  if (nameOffset < p) {
    throw StateError(
      '${log.fixture}: the full name is not after the EXTH block',
    );
  }
  final body = kept.takeBytes();
  final exthLength = 12 + body.length;
  final out = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(rec, 0, e))
    ..add(ascii.encode('EXTH'))
    ..add(be32(exthLength))
    ..add(be32(keptCount))
    ..add(body)
    ..add(Uint8List((4 - exthLength % 4) % 4));
  final newNameOffset = out.length;
  out.add(Uint8List.sublistView(rec, nameOffset));
  final r = out.takeBytes();
  ByteData.sublistView(r).setUint32(84, newNameOffset);
  return r;
}

// ------------------------------------------------------------------- PNG

Uint8List png(int w, int h, int r, int g, int b) {
  final raw = BytesBuilder();
  for (var y = 0; y < h; y++) {
    raw.addByte(0);
    for (var x = 0; x < w; x++) {
      raw.add([r, g, b]);
    }
  }
  final out = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final td = [...ascii.encode(type), ...data];
    out
      ..add(be32(data.length))
      ..add(td)
      ..add(be32(crc32(td)));
  }

  chunk('IHDR', [...be32(w), ...be32(h), 8, 2, 0, 0, 0]);
  chunk('IDAT', ZLibEncoder(level: 9).convert(raw.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}

List<int> be32(int v) => [
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
];
List<int> be16(int v) => [(v >> 8) & 0xFF, v & 0xFF];

// -------------------------------------------------------------- PalmDOC

Uint8List pdb(
  String name,
  String type,
  String creator,
  List<List<int>> records,
) {
  final h = Uint8List(78);
  final nb = ascii.encode(name);
  h.setRange(0, nb.length > 31 ? 31 : nb.length, nb);
  final d = ByteData.sublistView(h);
  d.setUint32(36, 0xD5A1B2C3); // creation date: any fixed value
  d.setUint32(40, 0xD5A1B2C3);
  h.setRange(60, 64, ascii.encode(type));
  h.setRange(64, 68, ascii.encode(creator));
  d.setUint32(68, records.length * 2);
  d.setUint16(76, records.length);
  final out = BytesBuilder()..add(h);
  var off = 78 + records.length * 8 + 2;
  for (var i = 0; i < records.length; i++) {
    out
      ..add(be32(off))
      ..add([0, 0, (i * 2) >> 8, (i * 2) & 0xFF]);
    off += records[i].length;
  }
  out.add([0, 0]);
  for (final r in records) {
    out.add(r);
  }
  return out.takeBytes();
}

Uint8List palmDoc(String name, List<int> text, {required bool compress}) {
  final records = <List<int>>[];
  for (var i = 0; i < text.length; i += 4096) {
    final chunk = Uint8List.fromList(
      text.sublist(i, i + 4096 > text.length ? text.length : i + 4096),
    );
    records.add(compress ? palmDocCompress(chunk) : chunk);
  }
  final r0 = [
    ...be16(compress ? 2 : 1),
    0,
    0,
    ...be32(text.length),
    ...be16(records.length),
    ...be16(4096),
    ...be32(0), //
  ];
  return pdb(name, 'TEXt', 'REAd', [r0, ...records]);
}

/// PalmDOC LZ77 to the MobileRead "PalmDOC" spec: back-references (11-bit
/// distance, length 3-10), space+char pairs, and 1-8 byte literal runs for
/// bytes 0x01-0x08 and 0x80-0xFF.
Uint8List palmDocCompress(Uint8List t) {
  final o = BytesBuilder();
  final lit = <int>[];
  void flush() {
    while (lit.isNotEmpty) {
      final k = lit.length < 8 ? lit.length : 8;
      o
        ..addByte(k)
        ..add(lit.sublist(0, k));
      lit.removeRange(0, k);
    }
  }

  var i = 0;
  while (i < t.length) {
    var bestLen = 0, bestDist = 0;
    for (var dist = 1; dist <= 2047 && dist <= i; dist++) {
      var l = 0;
      while (l < 10 && i + l < t.length && t[i - dist + l] == t[i + l]) {
        l++;
      }
      if (l > bestLen) {
        bestLen = l;
        bestDist = dist;
        if (l == 10) break;
      }
    }
    if (bestLen >= 3) {
      flush();
      final v = (bestDist << 3) | (bestLen - 3);
      o
        ..addByte(0x80 | (v >> 8))
        ..addByte(v & 0xFF);
      i += bestLen;
      continue;
    }
    final c = t[i];
    if (c == 0x20 && i + 1 < t.length && t[i + 1] >= 0x40 && t[i + 1] <= 0x7F) {
      flush();
      o.addByte(t[i + 1] ^ 0x80);
      i += 2;
      continue;
    }
    if (c == 0 || (c >= 0x09 && c <= 0x7F)) {
      flush();
      o.addByte(c);
    } else {
      lit.add(c);
      if (lit.length == 8) flush();
    }
    i++;
  }
  flush();
  return o.takeBytes();
}

// ------------------------------------------------------------------- FB2

String x(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// Paragraphs of lines [from, to) (0-based), joined, illustrations dropped.
List<String> paragraphs(List<String> lines, int from, int to) {
  final out = <String>[];
  final cur = <String>[];
  var inIllustration = false;
  void end() {
    if (cur.isNotEmpty) out.add(cur.join(' '));
    cur.clear();
  }

  for (var i = from; i < to && i < lines.length; i++) {
    final l = lines[i].trim();
    if (inIllustration) {
      if (l.endsWith(']')) inIllustration = false;
      continue;
    }
    if (l.startsWith('[Illustration')) {
      end();
      inIllustration = !l.endsWith(']');
      continue;
    }
    if (l.isEmpty) {
      end();
    } else {
      cur.add(l);
    }
  }
  end();
  return out;
}

/// Pride and Prejudice, Chapters I-III, from the text between the PG markers.
String prideFb2(List<String> lines) {
  int find(String s) {
    final i = lines.indexWhere((l) => l.trim() == s);
    if (i < 0) throw StateError('Pride and Prejudice has no "$s" line');
    return i;
  }

  // Chapter I starts after its illustration's caption; Chapter III runs to the
  // CHAPTER IV. heading.
  final c1 = find('Chapter I.]') + 1,
      c2 = find('CHAPTER II.'),
      c3 = find('CHAPTER III.'),
      c4 = find('CHAPTER IV.');
  final ch1 = paragraphs(lines, c1, c2),
      ch2 = paragraphs(lines, c2 + 1, c3),
      ch3 = paragraphs(lines, c3 + 1, c4);
  String ps(List<String> p) => p.map((s) => '<p>${x(s)}</p>').join('\n');
  final cover = base64Encode(png(60, 90, 120, 30, 50)),
      pic = base64Encode(png(16, 16, 10, 120, 10));
  String wrap(String b64) =>
      RegExp('.{1,76}').allMatches(b64).map((m) => m.group(0)).join('\n');
  return '''<?xml version="1.0" encoding="UTF-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
<description>
 <title-info>
  <genre>prose_classic</genre>
  <author><first-name>Jane</first-name><last-name>Austen</last-name></author>
  <book-title>Pride and Prejudice</book-title>
  <annotation><p>The first three chapters.</p></annotation>
  <coverpage><image l:href="#cover.png"/></coverpage>
  <lang>en</lang>
 </title-info>
 <publish-info><publisher>Arcana Fixtures</publisher></publish-info>
</description>
<body>
<title><p>Pride and Prejudice</p><p>by Jane Austen</p></title>
<epigraph><p>It is a truth universally acknowledged&#8230;</p><text-author>Chapter I</text-author></epigraph>
<section id="volume-1">
<title><p>Volume I</p></title>
<section id="chapter-1">
<title><p>Chapter I</p></title>
${ps(ch1.take(3).toList())}
<p>Mrs.&nbsp;Bennet&#8212;a note follows.<a l:href="#n1" type="note">[1]</a></p>
${ps(ch1.skip(3).toList())}
</section>
<section>
<title><p>Chapter II</p></title>
${ps(ch2.take(4).toList())}
<table><tr><th>Neighbour</th><th>Income</th></tr><tr><td>Mr. Bingley</td><td>four or five thousand a year</td></tr></table>
<empty-line/>
<poem><title><p>A stanza</p></title><stanza><v>It is a truth universally acknowledged,</v><v>that a single man in possession of a good fortune,</v><v>must be in want of a wife.</v></stanza></poem>
<image l:href="#pic.png"/>
<p><emphasis>Italic</emphasis>, <strong>bold</strong>, <strikethrough>struck</strikethrough> and <a l:href="#chapter-1">a link back</a>.</p>
${ps(ch2.skip(4).toList())}
</section>
<section>
<title><p>Chapter III</p></title>
${ps(ch3)}
</section>
</section>
</body>
<body name="notes">
<title><p>Notes</p></title>
<section id="n1"><title><p>1</p></title><p>A note, for the note-reference test.</p></section>
</body>
<binary id="cover.png" content-type="image/png">
${wrap(cover)}
</binary>
<binary id="pic.png" content-type="image/png">${wrap(pic)}</binary>
</FictionBook>
''';
}

Uint8List pushkinFb2() {
  final lines = bookLines(
    const LineSplitter().convert(utf8.decode(read('txt/pg5316.txt'))),
    (l) => l,
    'txt/pg5316.txt',
  );
  final stanzas = paragraphs(lines, 0, lines.length);
  final body = stanzas
      .map(
        (s) =>
            '<stanza>${s.split(RegExp(r'(?<=[,.;:!?—])\s+')).map((v) => '<v>${x(v)}</v>').join()}</stanza>',
      )
      .join('\n');
  final doc =
      '''<?xml version="1.0" encoding="windows-1251"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
<description><title-info><genre>poetry</genre>
<author><first-name>Александр</first-name><middle-name>Сергеевич</middle-name><last-name>Пушкин</last-name></author>
<book-title>Красавице, которая нюхала табак</book-title><lang>ru</lang></title-info></description>
<body><section><title><p>Красавице, которая нюхала табак</p></title>
<poem>
$body
</poem>
</section></body>
</FictionBook>
''';
  return cs.windows1251.encode(doc, invalidCharacter: 0x3F);
}

// ------------------------------------------------------------------- PDF

class PdfOut {
  final b = BytesBuilder();
  final offsets = <int, int>{};
  PdfOut(String version) {
    raw('%PDF-$version\n');
    b.add([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
  }
  void raw(String s) => b.add(latin1.encode(s));
  void obj(int n, String body) {
    offsets[n] = b.length;
    raw('$n 0 obj\n$body\nendobj\n');
  }

  void stream(int n, String dict, List<int> data) {
    offsets[n] = b.length;
    raw('$n 0 obj\n<< $dict /Length ${data.length} >>\nstream\n');
    b.add(data);
    raw('\nendstream\nendobj\n');
  }

  /// A classic xref section covering [nums], then trailer and %%EOF.
  int xref(
    String trailer,
    int size, {
    Iterable<int>? nums,
    int startxref = -1,
  }) {
    final at = b.length;
    raw('xref\n');
    if (nums == null) {
      raw('0 $size\n0000000000 65535 f \n');
      for (var i = 1; i < size; i++) {
        final o = offsets[i];
        raw(
          o == null
              ? '0000000000 00000 f \n'
              : '${o.toString().padLeft(10, '0')} 00000 n \n',
        );
      }
    } else {
      raw('0 1\n0000000000 65535 f \n');
      for (final n in nums) {
        raw('$n 1\n${offsets[n]!.toString().padLeft(10, '0')} 00000 n \n');
      }
    }
    raw(
      'trailer\n<< /Size $size $trailer >>\nstartxref\n${startxref < 0 ? at : startxref}\n%%EOF\n',
    );
    return at;
  }

  Uint8List get bytes => b.toBytes();
}

const _content = '0 0 1 rg 20 20 160 160 re f';

void _pages(PdfOut p, {int count = 3}) {
  p.obj(1, '<< /Type /Catalog /Pages 2 0 R >>');
  p.obj(
    2,
    '<< /Type /Pages /Kids [${[for (var i = 0; i < count; i++) '${3 + i} 0 R'].join(' ')}] /Count $count >>',
  );
  for (var i = 0; i < count; i++) {
    p.obj(
      3 + i,
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents ${3 + count} 0 R >>',
    );
  }
  p.stream(3 + count, '', latin1.encode(_content));
}

String hexUtf16(String s) =>
    '<FEFF${utf16(s, little: false).map((c) => c.toRadixString(16).padLeft(2, '0').toUpperCase()).join()}>';

void writePdfs() {
  // classic xref, PDFDocEncoding title with octal and paren escapes
  final classic = PdfOut('1.4');
  _pages(classic);
  classic.obj(
    7,
    r'<< /Title (Caf\351 Society \204 \(an excerpt\)) /Author (Jane Austen) /Producer (arcana fixtures) >>',
  );
  final classicXref = classic.xref('/Root 1 0 R /Info 7 0 R', 8);
  put('pdf/classic.pdf', classic.bytes);

  // UTF-16BE hex strings
  final u = PdfOut('1.4');
  _pages(u, count: 1);
  u.obj(
    5,
    '<< /Title ${hexUtf16('Война и мир')} /Author ${hexUtf16('Лев Толстой')} >>',
  );
  u.xref('/Root 1 0 R /Info 5 0 R', 6);
  put('pdf/utf16.pdf', u.bytes);

  // incremental update: a newer Info wins
  final inc = PdfOut('1.4');
  inc.b.clear();
  inc.b.add(classic.bytes);
  inc.offsets.addAll(classic.offsets);
  inc.obj(7, '<< /Title (Second Edition) /Author (Jane Austen) >>');
  inc.xref('/Root 1 0 R /Info 7 0 R /Prev $classicXref', 8, nums: [7]);
  put('pdf/incremental.pdf', inc.bytes);

  // encrypted: the Info strings would be ciphertext, so the title is not read
  final enc = PdfOut('1.4');
  _pages(enc);
  enc.obj(7, '<< /Title <8A3F11C0D2> >>');
  enc.obj(
    8,
    '<< /Filter /Standard /V 1 /R 2 /O <${'AB' * 32}> /U <${'CD' * 32}> /P -4 >>',
  );
  enc.xref(
    '/Root 1 0 R /Info 7 0 R /Encrypt 8 0 R /ID [<${'01' * 16}> <${'01' * 16}>]',
    9,
  );
  put('pdf/encrypted.pdf', enc.bytes);

  // startxref points into the header: readers rebuild the table by scanning
  final broken = PdfOut('1.4');
  _pages(broken);
  broken.obj(7, '<< /Title (Found By Scanning) >>');
  broken.xref('/Root 1 0 R /Info 7 0 R', 8, startxref: 9);
  put('pdf/broken-xref.pdf', broken.bytes);

  // PDF 1.5: Info inside a compressed object stream, located by a
  // Flate + PNG-Up-predicted cross-reference stream
  final s = PdfOut('1.5');
  _pages(s, count: 2);
  // objects 1-4 written; the object stream is 6 and holds 7 (Info) and 8
  const o7 =
      '<< /Title (Moby Dick; or, The Whale) /Author (Herman Melville) >>';
  const o8 = '<< /Kind (spare) >>';
  final head = '7 0 8 ${o7.length + 1} ';
  final objData = latin1.encode('$head$o7 $o8');
  s.stream(
    6,
    '/Type /ObjStm /N 2 /First ${head.length} /Filter /FlateDecode',
    ZLibEncoder().convert(objData),
  );
  final at = s.b.length;
  final rows = <List<int>>[
    [0, 0, 0, 255], // 0: free
    for (var n = 1; n <= 6; n++)
      s.offsets[n] == null ? [0, 0, 0, 0] : [1, ...be16(s.offsets[n]!), 0],
    [2, 0, 6, 0], // 7: in object stream 6 at index 0
    [2, 0, 6, 1], // 8: index 1
    [1, ...be16(at), 0], // 9: this xref stream
  ];
  final pred = BytesBuilder();
  var prev = List.filled(4, 0);
  for (final r in rows) {
    pred.addByte(2); // PNG "Up"
    for (var i = 0; i < 4; i++) {
      pred.addByte((r[i] - prev[i]) & 0xFF);
    }
    prev = r;
  }
  s.stream(
    9,
    '/Type /XRef /Size 10 /W [1 2 1] /Root 1 0 R /Info 7 0 R /Filter /FlateDecode /DecodeParms << /Columns 4 /Predictor 12 >>',
    ZLibEncoder().convert(pred.takeBytes()),
  );
  s.raw('startxref\n$at\n%%EOF\n');
  put('pdf/xrefstream.pdf', s.bytes);
}

// ------------------------------------------------------------------- CBZ

const comicInfo = '''<?xml version="1.0" encoding="utf-8"?>
<ComicInfo xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <Series>Test Strips</Series>
  <Number>1</Number>
  <Writer>Ann One, Bob Two</Writer>
  <Summary>Three coloured squares.</Summary>
  <Publisher>Arcana Fixtures</Publisher>
  <LanguageISO>en</LanguageISO>
  <Pages>
    <Page Image="0"/>
    <Page Image="1" Type="FrontCover"/>
    <Page Image="2"/>
  </Pages>
</ComicInfo>
''';

// ---------------------------------------------------------------- verify

/// Checks every fixture and returns what failed:
///   - no fixture names "gutenberg" in any case: in its raw bytes (ASCII,
///     UTF-16LE and UTF-16BE), in any ZIP entry of an EPUB, FB2.ZIP or CBZ,
///     or in the decompressed text of a PDB, MOBI or KF8;
///   - every fixture is under [maxFixtureBytes];
///   - every fixture imports through prepareImportSync as its format, and a
///     [Fixture.refusedAs] one is refused as unsupportedFormat with that id;
///   - the three Alice files read as "Alice's Adventures in Wonderland" by
///     Lewis Carroll with a cover, and the EPUB each opens as (converted or
///     not) names Gutenberg in no entry.
/// Converted books go to a fixed folder in the system temp folder, rewritten
/// on every run, never into the repository.
List<String> verify() {
  final problems = <String>[];
  final outDir = Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}arcana_make_fixtures',
  )..createSync(recursive: true);
  stdout.writeln('Verification (converted books in ${outDir.path}):');
  for (final f in fixtures) {
    final file = File('$outRoot/${f.path}');
    final bytes = file.readAsBytesSync();
    if (bytes.length >= maxFixtureBytes) {
      problems.add(
        '${f.path}: ${bytes.length} bytes, not under $maxFixtureBytes',
      );
    }
    for (final where in gutenbergIn(file, bytes)) {
      problems.add('${f.path}: names Gutenberg in $where');
    }
    String result;
    try {
      final r = prepareImportSync(file, outDir: outDir);
      result =
          '${r.format.name}${r.converted ? ', converted' : ''}, ${r.warnings.length} warnings';
      if (f.refusedAs != null) {
        problems.add(
          '${f.path}: imported as ${r.format.name}; it must be refused (${f.refusedAs})',
        );
      } else if (r.format != f.format) {
        problems.add(
          '${f.path}: detected as ${r.format.name}, not ${f.format.name}',
        );
      }
      if (f.path.contains('/alice.')) {
        final m = r.metadata;
        if (m.title != "Alice's Adventures in Wonderland") {
          problems.add('${f.path}: title "${m.title}"');
        }
        if (m.authors.join('; ') != 'Lewis Carroll') {
          problems.add('${f.path}: authors ${m.authors}');
        }
        if (m.cover == null) problems.add('${f.path}: no cover');
        final epub = File(r.readablePath);
        for (final where in gutenbergIn(epub, epub.readAsBytesSync())) {
          problems.add(
            '${f.path}: the EPUB it opens as names Gutenberg in $where',
          );
        }
        result +=
            ', title "${m.title}", authors ${m.authors}, cover ${m.coverMediaType}';
      }
    } on ImportException catch (e) {
      result = 'refused: ${e.kind.name} (${e.detected})';
      if (f.refusedAs == null ||
          e.kind != ImportErrorKind.unsupportedFormat ||
          e.detected != f.refusedAs) {
        problems.add('${f.path}: $e');
      }
    }
    stdout.writeln('  ${f.path}  ${bytes.length} bytes  $result');
  }
  return problems;
}

/// Where [file] (whose bytes are [bytes]) names Gutenberg: its raw bytes,
/// each entry of a ZIP, the decompressed text of a PDB.
List<String> gutenbergIn(File file, Uint8List bytes) {
  final out = <String>[if (namesInAnyEncoding(bytes)) 'its raw bytes'];
  final ext = file.path.substring(file.path.lastIndexOf('.'));
  final fs = FileSource.open(file);
  try {
    if (const {'.epub', '.zip', '.cbz'}.contains(ext)) {
      final zip = ZipReader.open(fs);
      for (final e in zip.entries) {
        if (!e.isDirectory &&
            namesInAnyEncoding(zip.read(e, maxBytes: 64 << 20))) {
          out.add('ZIP entry ${e.name}');
        }
      }
    } else if (const {'.pdb', '.mobi', '.azw3'}.contains(ext)) {
      final pdb = PdbFile.open(fs);
      if (pdb.type == 'TEXt') {
        final r0 = ByteData.sublistView(pdb.record(0));
        final compressed = r0.getUint16(0) == 2;
        for (var i = 1; i <= r0.getUint16(8); i++) {
          final text = compressed
              ? palmDocDecompress(pdb.record(i))
              : pdb.record(i);
          if (namesInAnyEncoding(text)) out.add('text record $i');
        }
      } else {
        final book = MobiFile.open(pdb);
        for (final h in {book.mobi, ?book.kf8}) {
          if (namesInAnyEncoding(book.rawText(h))) {
            out.add('the text of the header at record ${h.recordBase}');
          }
        }
      }
    }
  } finally {
    fs.close();
  }
  return out;
}

// ---------------------------------------------------------------- README

void writeReadme() {
  final rows = [
    for (final f in fixtures)
      '| `${f.path}` | ${f.format.name} | ${f.source} | ${f.how} | ${File('$outRoot/${f.path}').lengthSync()} |',
  ];
  File('$outRoot/README.md').writeAsStringSync('''# Test fixtures

Written by `make_fixtures.dart`, next to this file. To change a fixture, change the generator and run it again; do not edit this file by hand.

## How they are made

From the repository root:

    fvm dart run test/fixtures/make_fixtures.dart [corpusDir]

`corpusDir` is the Arcana test corpus of Project Gutenberg (PG) downloads (default: `\$ARCANA_CORPUS`, then `C:\\Projects\\MINE\\arcana_test_corpus\\katara`). The corpus is never committed: only the files the generator writes here are. Its `derived/` files are re-encodings of Project Gutenberg's plain-text files.

Every fixture is generated; none is a copy of a corpus file.

- **Text**: only the lines between the `*** START OF THE PROJECT GUTENBERG EBOOK … ***` and `*** END OF … ***` markers are kept, less any line left that names Project Gutenberg. The `derived/` files keep their encoding and are cut on line boundaries; the Pride and Prejudice files are cut and encoded from the UTF-8 original, as listed below.
- **PalmDOC and FictionBook**: containers the generator writes around that text.
- **Alice EPUB**: Project Gutenberg's EPUB 3 of ebook #11 with the PG matter removed outright: the PG header element, the licence document (with its manifest, spine, NCX and nav entries), every Ebookmaker generator meta, the CSS rules for the removed header and footer, and the OPF's source. Its gutenberg.org identifier is replaced by `$aliceUid`. Every chapter, the cover and the other images, the EPUB 3 nav and the EPUB 2 NCX stay.
- **Alice MOBI 7 and KF8**: Project Gutenberg's own ebook #11 files, scrubbed in place at the same length, so that every byte offset the formats rely on (filepos targets, FDST flows, skeleton and fragment offsets, index offsets) still holds. Each text record is decompressed, scrubbed and recompressed to the same decoded size, with its trailing entries kept. The text of the PG header and footer becomes spaces, with the tags left in place. Any other text or attribute that names Project Gutenberg is blanked; an id or class keeps its length with x's, and a link to gutenberg.org becomes a link into the reserved `example.invalid` domain. A table-of-contents label that names it is blanked the same way. The real-world structure the converter tests rely on stays as it was: indexes, `kindle:` URIs, skeletons and fragments, FDST, EXTH, the images and the cover.
- **PDF and CBZ**: synthetic.

`.gitattributes` here turns off git's line-ending conversion, because the fixtures are byte-exact: CRLF and LF text, and byte offsets inside the PDFs and PDBs.

## Public domain, with no Project Gutenberg mark

Every text here is in the public domain in the United States. The Project Gutenberg header, footer and name are stripped entirely from every fixture, so no fixture carries the Project Gutenberg mark and none needs the Project Gutenberg licence, which places no restriction on copying a work that is public domain in the United States once all references to Project Gutenberg are removed.

No fixture comes from a third-party repository. No third-party FB2 is used: the corpus's own FB2 books are left out because their provenance can't be shown, and the FB2 fixtures are synthetic, written by the generator around public-domain text. The LGPL libmobi samples in the corpus are not used either.

## What the generator checks

Before it writes this file, the generator checks its own output and exits non-zero if any check fails:

- No fixture names "gutenberg", in any case. The check covers its raw bytes (ASCII, UTF-16LE and UTF-16BE), every ZIP entry of an EPUB, FB2.ZIP or CBZ, and the decompressed text of a PDB, MOBI or KF8.
- Every fixture is under 300 KB ($maxFixtureBytes bytes).
- Every fixture imports through `prepareImportSync` as the format listed below. The one exception is `txt/xiyouji-big5.txt`, which must be refused as `unsupportedFormat` (detected `txt-big5`).
- The three Alice files read as "Alice's Adventures in Wonderland" by Lewis Carroll, with a cover, and the EPUB each one opens as names Project Gutenberg in no entry.

Converted books go to `arcana_make_fixtures` in the system temp folder, never into the repository.

## The fixtures

One line per file.

| fixture | format | source | how it was made | bytes |
| --- | --- | --- | --- | --- |
${rows.join('\n')}
''');
}
