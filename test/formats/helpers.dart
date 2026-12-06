import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/formats/src/epub_reader.dart'
    show decodeXmlBytes, resolveHref;
import 'package:arcana_ebook_reader/formats/src/file_source.dart';
import 'package:arcana_ebook_reader/formats/src/zip_reader.dart';
import 'package:arcana_ebook_reader/formats/src/zip_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

final sep = Platform.pathSeparator;

File fixture(String rel) =>
    File('test$sep${'fixtures'}$sep${rel.replaceAll('/', sep)}');
Uint8List fixtureBytes(String rel) => fixture(rel).readAsBytesSync();

/// Every fixture with the format it must be detected as. Big5 is detected
/// as text and then refused at decode time.
const fixtureFormats = <String, BookFormat>{
  'epub/alice.epub': BookFormat.epub,
  'mobi7/alice.mobi': BookFormat.mobi7,
  'kf8/alice.azw3': BookFormat.kf8,
  'palmdoc/pride-none.pdb': BookFormat.palmDoc,
  'palmdoc/pride-lz77.pdb': BookFormat.palmDoc,
  'fb2/pride.fb2': BookFormat.fb2,
  'fb2/pushkin-cp1251.fb2': BookFormat.fb2,
  'fb2zip/pride.fb2.zip': BookFormat.fb2Zip,
  'pdf/classic.pdf': BookFormat.pdf,
  'pdf/utf16.pdf': BookFormat.pdf,
  'pdf/incremental.pdf': BookFormat.pdf,
  'pdf/encrypted.pdf': BookFormat.pdf,
  'pdf/broken-xref.pdf': BookFormat.pdf,
  'pdf/xrefstream.pdf': BookFormat.pdf,
  'cbz/comic.cbz': BookFormat.cbz,
  'cbz/plain.cbz': BookFormat.cbz,
  'txt/pride-utf8.txt': BookFormat.txt,
  'txt/pride-utf8-bom.txt': BookFormat.txt,
  'txt/pride-utf16le-bom.txt': BookFormat.txt,
  'txt/pride-utf16be.txt': BookFormat.txt,
  'txt/dumas-cp1252.txt': BookFormat.txt,
  'txt/pushkin-cp1251.txt': BookFormat.txt,
  'txt/pushkin-koi8r.txt': BookFormat.txt,
  'txt/rashomon-sjis.txt': BookFormat.txt,
  'txt/rashomon-eucjp.txt': BookFormat.txt,
  'txt/xiyouji-gbk.txt': BookFormat.txt,
  'txt/xiyouji-big5.txt': BookFormat.txt,
};

/// One fixture per format, for the per-format robustness sweeps.
const onePerFormat = <BookFormat, String>{
  BookFormat.epub: 'epub/alice.epub',
  BookFormat.pdf: 'pdf/classic.pdf',
  BookFormat.mobi7: 'mobi7/alice.mobi',
  BookFormat.kf8: 'kf8/alice.azw3',
  BookFormat.palmDoc: 'palmdoc/pride-lz77.pdb',
  BookFormat.fb2: 'fb2/pride.fb2',
  BookFormat.fb2Zip: 'fb2zip/pride.fb2.zip',
  BookFormat.txt: 'txt/pride-utf8.txt',
  BookFormat.cbz: 'cbz/comic.cbz',
};

/// Scratch space under the system temp folder, never inside the repository.
/// Files are overwritten by name on every run; nothing is deleted.
final scratchRoot = '${Directory.systemTemp.path}${sep}arcana_formats_test';

Directory outDir(String name) =>
    Directory('$scratchRoot$sep$name')..createSync(recursive: true);

File scratch(String name, List<int> bytes) {
  final f = File('$scratchRoot${sep}in$sep${name.replaceAll('/', sep)}');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes);
  return f;
}

ImportResult imp(File f, {String out = 'out'}) =>
    prepareImportSync(f, outDir: outDir(out));

ImportException importError(File f, {String out = 'out'}) {
  try {
    imp(f, out: out);
  } on ImportException catch (e) {
    return e;
  }
  fail('expected an ImportException for ${f.path}');
}

Matcher isImportError(ImportErrorKind kind, {String? detected}) =>
    isA<ImportException>()
        .having((e) => e.kind, 'kind', kind)
        .having(
          (e) => detected == null || e.detected == detected,
          'detected == $detected',
          isTrue,
        );

/// "unexpected" marks an exception no check anticipated (prepare.dart _typed).
void expectAnticipated(ImportException e) => expect(
  e.message,
  isNot(contains('unexpected')),
  reason: 'an unchecked failure path: $e',
);

/// Bytes of [b] with [n] random bytes replaced, reproducibly from [seed].
Uint8List mutate(Uint8List b, int seed, {int n = 8, int from = 0}) {
  final r = Random(seed), out = Uint8List.fromList(b);
  for (var i = 0; i < n; i++) {
    out[from + r.nextInt(out.length - from)] = r.nextInt(256);
  }
  return out;
}

/// A ZIP (via the library's own writer) for test inputs built on the fly.
Uint8List zipBytes(
  Map<String, List<int>> files, {
  Set<String> stored = const {},
}) {
  // One part file per test process: test files run in parallel.
  final f = File('$scratchRoot${sep}zip-$pid.part')
    ..parent.createSync(recursive: true);
  final raf = f.openSync(mode: FileMode.write);
  final w = ZipWriter(raf);
  for (final e in files.entries) {
    w.add(e.key, e.value, compress: !stored.contains(e.key));
  }
  w.finish();
  raf.closeSync();
  return f.readAsBytesSync();
}

/// A small, valid EPUB 3 plus [extra] entries (for the DRM cases).
Uint8List miniEpub({Map<String, String> extra = const {}}) => zipBytes(
  {
    'mimetype': 'application/epub+zip'.codeUnits,
    'META-INF/container.xml':
        '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'
            .codeUnits,
    'OEBPS/content.opf':
        '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
                '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">x</dc:identifier><dc:title>Mini</dc:title>'
                '<dc:language>en</dc:language></metadata><manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/>'
                '</manifest><spine><itemref idref="c"/></spine></package>'
            .codeUnits,
    'OEBPS/c.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c</title></head><body><p>Hi</p></body></html>'
        .codeUnits,
    for (final e in extra.entries) e.key: e.value.codeUnits,
  },
  stored: {'mimetype'},
);

class EpubSummary {
  final List<String> spine;
  final Map<String, String> docs; // spine and other XHTML: path -> text
  final List<String> navLabels;
  final int images;
  final String opf;
  EpubSummary(this.spine, this.docs, this.navLabels, this.images, this.opf);
}

const _xhtmlNs = 'http://www.w3.org/1999/xhtml';

/// What the EPUB reader relies on, checked on every converted book:
/// `mimetype` first and stored; container -> OPF 3.0 with identifier, title,
/// language and dcterms:modified; every manifest item present and every
/// archive file listed; one nav; a non-empty spine; every XHTML document
/// well-formed XHTML; every internal link, fragment, image and stylesheet
/// reference resolving inside the book; no `kindle:` URI left in any entry.
///
/// [kindleUris] false skips the last check, for a damaged source whose own
/// markup was mangled into text (the fuzz sweep): a `kindle:` string the
/// parser could no longer see as an attribute is not a converter miss.
EpubSummary expectValidEpub(String path, {bool kindleUris = true}) {
  final fs = FileSource.open(File(path));
  try {
    final zip = ZipReader.open(fs);
    expect(zip.entries.first.name, 'mimetype');
    expect(zip.entries.first.method, 0, reason: 'mimetype must be stored');
    expect(
      String.fromCharCodes(zip.read(zip.entries.first, maxBytes: 64)),
      'application/epub+zip',
    );
    String text(String name) {
      final e = zip.find(name);
      expect(e, isNotNull, reason: '$name missing from $path');
      return decodeXmlBytes(zip.read(e!, maxBytes: 64 << 20));
    }

    final container = XmlDocument.parse(text('META-INF/container.xml'));
    final opfPath = container
        .findAllElements('rootfile', namespace: '*')
        .first
        .getAttribute('full-path')!;
    final opfText = text(opfPath);
    final opf = XmlDocument.parse(opfText).rootElement;
    expect(opf.getAttribute('version'), '3.0');
    final base = opfPath.contains('/')
        ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1)
        : '';
    final meta = opf.findElements('metadata', namespace: '*').single;
    final uid = opf.getAttribute('unique-identifier');
    expect(
      meta
          .findElements('identifier', namespace: '*')
          .where((e) => e.getAttribute('id') == uid),
      hasLength(1),
    );
    expect(
      meta.findElements('title', namespace: '*').single.innerText.trim(),
      isNotEmpty,
    );
    expect(
      meta.findElements('language', namespace: '*').single.innerText.trim(),
      isNotEmpty,
    );
    expect(
      meta
          .findElements('meta', namespace: '*')
          .where((m) => m.getAttribute('property') == 'dcterms:modified'),
      hasLength(1),
    );

    final items =
        <String, (String, String, String)>{}; // id -> (path, type, props)
    for (final i in opf.findAllElements('item', namespace: '*')) {
      final id = i.getAttribute('id')!;
      expect(
        items.containsKey(id),
        isFalse,
        reason: 'duplicate manifest id $id',
      );
      final p = resolveHref(base, i.getAttribute('href')!);
      expect(zip.find(p), isNotNull, reason: 'manifest item $p missing');
      items[id] = (
        p,
        i.getAttribute('media-type')!,
        i.getAttribute('properties') ?? '',
      );
    }
    final listed = {for (final v in items.values) v.$1};
    for (final e in zip.entries) {
      if (e.isDirectory) continue;
      // Every entry, text or not: a `kindle:` URI the KF8 and MOBI converters
      // failed to rewrite shows up as these bytes (AC2).
      if (kindleUris) {
        final bytes = zip.read(e, maxBytes: 64 << 20);
        expect(
          latin1.decode(bytes),
          isNot(contains('kindle:')),
          reason: '${e.name} in $path still has a kindle: URI',
        );
      }
      if (e.name == 'mimetype' ||
          e.name.startsWith('META-INF/') ||
          e.name == opfPath) {
        continue;
      }
      expect(
        listed,
        contains(e.name),
        reason: '${e.name} is in the archive but not the manifest',
      );
    }
    final navs = items.values
        .where((v) => v.$3.split(' ').contains('nav'))
        .toList();
    expect(navs, hasLength(1));
    final spine = [
      for (final r in opf.findAllElements('itemref', namespace: '*'))
        (items[r.getAttribute('idref')] ??
                fail('spine idref ${r.getAttribute('idref')} not in manifest'))
            .$1,
    ];
    expect(spine, isNotEmpty);

    final docs = <String, XmlDocument>{}, raw = <String, String>{};
    for (final v in items.values.where(
      (v) => v.$2 == 'application/xhtml+xml',
    )) {
      raw[v.$1] = text(v.$1);
      try {
        docs[v.$1] = XmlDocument.parse(raw[v.$1]!);
      } on XmlException catch (e) {
        fail('${v.$1} in $path is not well-formed: $e');
      }
      expect(docs[v.$1]!.rootElement.localName, 'html');
      expect(docs[v.$1]!.rootElement.namespaceUri, _xhtmlNs);
    }
    final ids = {
      for (final MapEntry(:key, :value) in docs.entries)
        key: {
          for (final e in value.descendants.whereType<XmlElement>())
            ?e.getAttribute('id'),
        },
    };
    for (final MapEntry(key: doc, value: d) in docs.entries) {
      final dir = doc.contains('/')
          ? doc.substring(0, doc.lastIndexOf('/') + 1)
          : '';
      for (final e in d.descendants.whereType<XmlElement>()) {
        final attr = switch (e.localName) {
          'a' || 'link' => 'href',
          'img' => 'src',
          _ => null,
        };
        final ref = attr == null ? null : e.getAttribute(attr);
        if (ref == null ||
            ref.isEmpty ||
            RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(ref)) {
          continue;
        }
        final target = ref.startsWith('#') ? doc : resolveHref(dir, ref);
        expect(
          zip.find(target),
          isNotNull,
          reason: '$doc: $attr="$ref" points at nothing',
        );
        final hash = ref.indexOf('#');
        if (hash >= 0 && ids.containsKey(target)) {
          final String frag;
          try {
            frag = Uri.decodeComponent(ref.substring(hash + 1));
          } on ArgumentError {
            fail('$doc: "$ref" has an invalid percent-escape');
          }
          expect(
            ids[target],
            contains(frag),
            reason: '$doc: fragment of "$ref" is not an id in $target',
          );
        }
      }
    }
    for (final v in items.values.where((v) => v.$2 == 'text/css')) {
      final css = text(v.$1);
      final dir = v.$1.contains('/')
          ? v.$1.substring(0, v.$1.lastIndexOf('/') + 1)
          : '';
      for (final m in RegExp(
        r'''url\(\s*['"]?([^'")]+)['"]?\s*\)''',
      ).allMatches(css)) {
        final ref = m.group(1)!;
        if (ref.startsWith('data:') || ref == 'none') continue;
        expect(
          zip.find(resolveHref(dir, ref)),
          isNotNull,
          reason: '${v.$1}: url($ref) points at nothing',
        );
      }
    }
    final nav = docs[navs.single.$1]!;
    final labels = [
      for (final a in nav.findAllElements('a', namespace: '*'))
        a.innerText.trim(),
    ];
    expect(labels, isNotEmpty, reason: 'nav has no entries');
    final images = items.values
        .where((v) => v.$2.startsWith('image/') && v.$2 != 'image/svg+xml')
        .length;
    return EpubSummary(spine, raw, labels, images, opfText);
  } finally {
    fs.close();
  }
}
