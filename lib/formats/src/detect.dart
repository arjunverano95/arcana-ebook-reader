import 'dart:convert';
import 'dart:typed_data';

import 'bin.dart';
import 'errors.dart';
import 'file_source.dart';
import 'images.dart';
import 'mobi.dart';
import 'model.dart';
import 'pdb.dart';
import 'text/codecs.dart';
import 'text/detect_encoding.dart';
import 'zip_reader.dart';

/// What the content says the file is. The extension is never consulted.
class Detection {
  final BookFormat format;

  /// The evidence, e.g. `ZIP with mimetype application/epub+zip`.
  final String why;
  final ZipReader? zip;

  /// FB2.ZIP: the FictionBook entry inside [zip].
  final ZipEntry? entry;
  final PdbFile? pdb;
  final MobiFile? mobi;

  const Detection(
    this.format,
    this.why, {
    this.zip,
    this.entry,
    this.pdb,
    this.mobi,
  });
}

Never _unsupported(String detected, String message) => throw ImportException(
  ImportErrorKind.unsupportedFormat,
  message,
  detected: detected,
);

Never _unknown(String detected, String message) => throw ImportException(
  ImportErrorKind.unknownFormat,
  message,
  detected: detected,
);

Never _drm(String detected, String message) => throw ImportException(
  ImportErrorKind.drmProtected,
  message,
  detected: detected,
);

/// Runs [f]; an error that does not yet say what the file looked like gets
/// [detected], so "truncated" reads as "truncated EPUB" in a bug report.
T _as<T>(String detected, T Function() f) {
  try {
    return f();
  } on ImportException catch (e) {
    if (e.detected != null) rethrow;
    throw ImportException(e.kind, e.message, detected: detected);
  }
}

/// Identifies [src] by magic bytes and, for ZIP and PDB, by what the
/// container holds. Throws a typed [ImportException] for an empty, unknown,
/// unsupported, DRM-protected or structurally broken file.
Detection sniff(FileSource src) {
  if (src.length == 0) {
    throw const ImportException(
      ImportErrorKind.empty,
      'the file is empty (0 bytes)',
    );
  }
  final head = src.readUpTo(0, 4096);

  if (head.length >= 4 &&
      head[0] == 0x50 &&
      head[1] == 0x4B &&
      const [(3, 4), (5, 6), (7, 8)].contains((head[2], head[3]))) {
    return _zip(src, head);
  }
  if (indexOfBytes(head, '%PDF-'.codeUnits, limit: 1024) >= 0) {
    return const Detection(BookFormat.pdf, '%PDF- header');
  }
  if (hasPrefix(head, 'Rar!\x1A\x07'.codeUnits)) {
    _unsupported('cbr', 'RAR archives (CBR) are not supported yet');
  }
  if (hasPrefix(head, const [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) {
    _unsupported('cb7', '7-Zip archives (CB7) are not supported');
  }
  if (hasPrefix(head, 'AT&TFORM'.codeUnits)) {
    _unsupported('djvu', 'DjVu is not supported');
  }
  if (hasPrefix(head, 'TPZ'.codeUnits)) {
    _unsupported('topaz', 'Kindle Topaz books are not supported');
  }
  if (hasPrefix(head, 'CONT\x02\x00'.codeUnits)) {
    _unsupported('kfx', 'Kindle KFX books are not supported');
  }
  if (hasPrefix(head, const [0xEA, 0x44, 0x52, 0x4D, 0x49, 0x4F, 0x4E, 0xEE])) {
    _drm('kfx', 'Kindle KFX book with DRM');
  }
  if (hasPrefix(head, 'ITOLITLS'.codeUnits)) {
    _unsupported('lit', 'Microsoft Reader LIT is not supported');
  }
  if (hasPrefix(head, 'ITSF'.codeUnits)) {
    _unsupported('chm', 'CHM help files are not supported');
  }
  if (hasPrefix(head, '%!PS'.codeUnits)) {
    _unsupported('postscript', 'PostScript is not supported');
  }

  final pdb = _pdbType(head, src.length);
  if (pdb != null) return _palm(src, pdb);

  final image = sniffImage(head);
  if (image != null) {
    _unknown(image.mime, 'an image (${image.mime}), not a book');
  }
  for (final (sig, at, what) in _binaries) {
    if (hasPrefix(head, sig, at)) _unknown(what, 'a $what file, not a book');
  }
  return _text(head);
}

const _binaries = <(List<int>, int, String)>[
  ([0x1F, 0x8B], 0, 'gzip'),
  ([0x42, 0x5A, 0x68], 0, 'bzip2'),
  ([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00], 0, 'xz'),
  ([0x4D, 0x5A], 0, 'Windows executable'),
  ([0x7F, 0x45, 0x4C, 0x46], 0, 'ELF executable'),
  ([0x49, 0x44, 0x33], 0, 'MP3 audio'),
  ([0x4F, 0x67, 0x67, 0x53], 0, 'Ogg media'),
  ([0x66, 0x74, 0x79, 0x70], 4, 'MP4 media'),
  (
    [
      0x53,
      0x51,
      0x4C,
      0x69,
      0x74,
      0x65,
      0x20,
      0x66,
      0x6F,
      0x72,
      0x6D,
      0x61,
      0x74,
      0x20,
      0x33,
      0x00,
    ],
    0,
    'SQLite database',
  ),
  (
    [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1],
    0,
    'legacy Office document',
  ),
  ([0x00, 0x61, 0x73, 0x6D], 0, 'WebAssembly'),
];

// ---------------------------------------------------------------- ZIP

bool _junk(String name) {
  final base = name.split('/').last;
  return name.startsWith('__MACOSX/') ||
      name.contains('/__MACOSX/') ||
      base == '.DS_Store' ||
      base == 'Thumbs.db' ||
      base == 'desktop.ini' ||
      base.startsWith('._');
}

bool _comicSide(String name) {
  final n = name.toLowerCase();
  return n.endsWith('comicinfo.xml') ||
      n.endsWith('.nfo') ||
      n.endsWith('.sfv') ||
      n.endsWith('.txt') ||
      n.endsWith('.xml') ||
      n.endsWith('.json') ||
      n.endsWith('.url');
}

Detection _zip(FileSource src, Uint8List head) {
  // The first local header names the archive before the directory is read,
  // so a truncated EPUB is reported as an EPUB.
  var hint = 'zip';
  if (hasPrefix(head, 'mimetype'.codeUnits, 30) &&
      hasPrefix(head, 'application/epub+zip'.codeUnits, 38)) {
    hint = 'epub';
  }
  final zip = _as(hint, () => ZipReader.open(src));
  final files = zip.entries.where((e) => !e.isDirectory).toList();
  if (files.isEmpty) _unknown('zip', 'an empty ZIP archive');

  final mt = zip.find('mimetype');
  final mime = mt == null ? '' : latin1.decode(zip.prefix(mt, 128)).trim();
  if (mime.startsWith('application/vnd.oasis.opendocument')) {
    _unsupported('odf', 'OpenDocument files are not supported ($mime)');
  }
  if (zip.find('[Content_Types].xml') != null) {
    final word = zip.entries.any((e) => e.name.startsWith('word/'));
    _unsupported(
      word ? 'docx' : 'ooxml',
      word
          ? 'Word documents (DOCX) are not supported'
          : 'Office documents are not supported',
    );
  }
  final container = zip.findIgnoreCase('META-INF/container.xml');
  if (mime == 'application/epub+zip' || container != null) {
    _as('epub', () => _epubDrm(zip));
    return Detection(
      BookFormat.epub,
      mime == 'application/epub+zip'
          ? 'ZIP with mimetype application/epub+zip'
          : 'ZIP with META-INF/container.xml',
      zip: zip,
    );
  }

  final content = files.where((e) => !_junk(e.name)).toList();
  final fb2s = content
      .where((e) => e.name.toLowerCase().endsWith('.fb2'))
      .toList();
  if (fb2s.length > 1) {
    _unsupported(
      'fb2Zip',
      'the ZIP holds ${fb2s.length} FictionBook files; import them one at a time',
    );
  }
  final candidate = fb2s.isNotEmpty
      ? fb2s.first
      : (content.length == 1 ? content.first : null);
  if (candidate != null) {
    if (isFictionBook(zip.prefix(candidate, 4096))) {
      return Detection(
        BookFormat.fb2Zip,
        'ZIP holding FictionBook ${candidate.name}',
        zip: zip,
        entry: candidate,
      );
    }
    if (fb2s.isNotEmpty) {
      corrupt(
        '${candidate.name} in the ZIP is not a FictionBook document',
        detected: 'fb2Zip',
      );
    }
  }

  final images = content.where((e) => looksLikeImageName(e.name)).length;
  final others = content
      .where((e) => !looksLikeImageName(e.name) && !_comicSide(e.name))
      .length;
  if (images > 0 && images >= (images + others) * 0.8) {
    return Detection(BookFormat.cbz, 'ZIP of $images images', zip: zip);
  }
  _unknown(
    'zip',
    'a ZIP archive that is not an EPUB, FB2.ZIP or comic (${content.length} files)',
  );
}

const fontObfuscation = {
  'http://www.idpf.org/2008/embedding',
  'http://ns.adobe.com/pdf/enc#RC',
};
final _encMethod = RegExp(
  r'''<(?:[\w-]+:)?EncryptionMethod\b[^>]*\bAlgorithm\s*=\s*["']([^"']+)["']''',
);

/// DRM per EPUB OCF: Adobe ADEPT (rights.xml), Readium LCP (license.lcpl),
/// Apple FairPlay (sinf.xml), or any encryption.xml method other than font
/// obfuscation, which a reader can undo without a key.
void _epubDrm(ZipReader zip) {
  if (zip.findIgnoreCase('META-INF/rights.xml') != null) {
    _drm('epub', 'EPUB with Adobe DRM (META-INF/rights.xml)');
  }
  if (zip.findIgnoreCase('META-INF/license.lcpl') != null ||
      zip.findIgnoreCase('license.lcpl') != null) {
    _drm('epub', 'EPUB with Readium LCP DRM (license.lcpl)');
  }
  if (zip.findIgnoreCase('META-INF/sinf.xml') != null) {
    _drm('epub', 'EPUB with Apple FairPlay DRM (META-INF/sinf.xml)');
  }
  final enc = zip.findIgnoreCase('META-INF/encryption.xml');
  if (enc == null) return;
  final xml = utf8.decode(
    zip.read(enc, maxBytes: 4 << 20),
    allowMalformed: true,
  );
  final bad = {for (final m in _encMethod.allMatches(xml)) m.group(1)!}
      .difference(fontObfuscation);
  if (bad.isNotEmpty) {
    _drm('epub', 'EPUB with encrypted content (${bad.join(', ')})');
  }
}

// ---------------------------------------------------------------- PDB

/// The PDB type+creator when [head] looks like a Palm database: a
/// NUL-terminated 32-byte name, printable type/creator, records listed.
String? _pdbType(Uint8List head, int length) {
  if (head.length < 68) return null;
  if (!head.sublist(0, 32).contains(0)) return null;
  for (var i = 60; i < 68; i++) {
    if (head[i] < 0x20 || head[i] > 0x7E) return null;
  }
  final tc = String.fromCharCodes(head, 60, 68);
  const known = {
    'BOOKMOBI',
    'TEXtREAd',
    'PNRdPPrs',
    'DataPlkr',
    'TEXtTlDc',
    'ToGoToGo',
    'SDocSilX',
  };
  if (!known.contains(tc)) {
    // An unknown type must at least have a sane record table.
    if (head.length < 86) return null;
    final n = Bin(head).u16(76);
    final first = Bin(head).u32(78);
    if (n == 0 || first < 78 + n * 8 || first > length) return null;
  }
  return tc;
}

Detection _palm(FileSource src, String tc) {
  switch (tc) {
    case 'BOOKMOBI':
      final pdb = _as('mobi', () => PdbFile.open(src));
      final mobi = _as('mobi', () => MobiFile.open(pdb));
      if (mobi.kf8 != null) {
        final joint = !identical(mobi.kf8, mobi.mobi);
        return Detection(
          BookFormat.kf8,
          joint
              ? 'PDB BOOKMOBI, MOBI7+KF8 joint file (KF8 at record ${mobi.kf8!.recordBase})'
              : 'PDB BOOKMOBI, MOBI version ${mobi.mobi.version}',
          pdb: pdb,
          mobi: mobi,
        );
      }
      return Detection(
        BookFormat.mobi7,
        'PDB BOOKMOBI, MOBI version ${mobi.mobi.version}',
        pdb: pdb,
        mobi: mobi,
      );
    case 'TEXtREAd':
      final pdb = _as('palmDoc', () => PdbFile.open(src));
      return Detection(BookFormat.palmDoc, 'PDB TEXtREAd (PalmDOC)', pdb: pdb);
    case 'PNRdPPrs':
      _unsupported('ereader', 'eReader PDB books are not supported');
    case 'DataPlkr':
      _unsupported('plucker', 'Plucker PDB books are not supported');
    default:
      _unsupported('pdb', 'Palm database of type $tc is not a supported book');
  }
}

// --------------------------------------------------------------- text

/// [b] decoded far enough to read its markup: BOM, then the UTF-16 NUL
/// pattern, else Latin-1 (every markup byte of interest is ASCII).
String _sniffText(Uint8List b) {
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    return utf8.decode(b.sublist(3), allowMalformed: true);
  }
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    return utf16le.decodeAll(Uint8List.sublistView(b, 2));
  }
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    return utf16be.decodeAll(Uint8List.sublistView(b, 2));
  }
  final u16 = utf16ByNulPattern(b);
  if (u16 != null) return u16.decodeAll(b);
  return latin1.decode(b);
}

final _rootRe = RegExp(r'<(?:[A-Za-z_][\w.\-]*:)?([A-Za-z_][\w.\-]*)[\s/>]');

/// The markup prologue: whether there is an `<?xml` declaration, whether a
/// doctype names HTML, and the root element's local name (null if not seen).
({bool prolog, bool htmlDoctype, String? root}) markupRoot(String s) {
  var i = 0, prolog = false, htmlDoctype = false;
  while (i < s.length) {
    final c = s.codeUnitAt(i);
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xFEFF) {
      i++;
      continue;
    }
    if (s.startsWith('<?', i)) {
      if (s.startsWith('<?xml', i)) prolog = true;
      final e = s.indexOf('?>', i);
      if (e < 0) break;
      i = e + 2;
    } else if (s.startsWith('<!--', i)) {
      final e = s.indexOf('-->', i);
      if (e < 0) break;
      i = e + 3;
    } else if (s.length >= i + 9 &&
        s.substring(i, i + 9).toUpperCase() == '<!DOCTYPE') {
      final e = s.indexOf('>', i);
      if (e < 0) break;
      if (s.substring(i, e).toLowerCase().contains('html')) htmlDoctype = true;
      i = e + 1;
    } else {
      final m = _rootRe.matchAsPrefix(s, i);
      return (prolog: prolog, htmlDoctype: htmlDoctype, root: m?.group(1));
    }
  }
  return (prolog: prolog, htmlDoctype: htmlDoctype, root: null);
}

bool isFictionBook(Uint8List head) =>
    head.isNotEmpty && markupRoot(_sniffText(head)).root == 'FictionBook';

Detection _text(Uint8List head) {
  final bom =
      (head.length >= 3 &&
          head[0] == 0xEF &&
          head[1] == 0xBB &&
          head[2] == 0xBF) ||
      (head.length >= 2 &&
          ((head[0] == 0xFF && head[1] == 0xFE) ||
              (head[0] == 0xFE && head[1] == 0xFF)));
  if (!bom && utf16ByNulPattern(head) == null) {
    var nul = 0, ctl = 0;
    for (final c in head) {
      if (c == 0) {
        nul++;
      } else if (c < 0x09 || (c > 0x0D && c < 0x20 && c != 0x1B)) {
        ctl++;
      }
    }
    if (nul > 0 || ctl > head.length * 0.02) {
      _unknown('binary', 'binary data in no format this reader knows');
    }
  }
  final s = _sniffText(head);
  final t = s.trimLeft().replaceFirst('﻿', '');
  if (t.startsWith(r'{\rtf')) {
    _unsupported('rtf', 'RTF documents are not supported');
  }
  if (t.startsWith('<')) {
    final m = markupRoot(t);
    if (m.root == 'FictionBook') {
      return const Detection(BookFormat.fb2, 'XML root element FictionBook');
    }
    if (m.htmlDoctype || m.root?.toLowerCase() == 'html') {
      _unsupported('html', 'HTML files are not supported yet');
    }
    if (m.prolog) {
      _unknown(
        'xml',
        'an XML document (root ${m.root ?? 'unknown'}), not a book',
      );
    }
  }
  return const Detection(BookFormat.txt, 'plain text');
}
