import 'dart:io';
import 'dart:typed_data';

import 'errors.dart';
import 'images.dart';
import 'model.dart';
import 'xhtml.dart';
import 'zip_writer.dart';

class _Item {
  final String id, href, mediaType;
  String? properties;
  _Item(this.id, this.href, this.mediaType, [this.properties]);
}

/// Writes an EPUB 3 straight to disk, document by document, so a converter
/// never holds the whole book. The output is deterministic: the same input
/// gives the same bytes (fixed ZIP dates, fixed `dcterms:modified`, an
/// identifier derived from the source hash, ids and order as added). That
/// keeps CFIs stable when a book is converted again.
///
/// The file is written to `<path>.part` and renamed on [finish], so a failed
/// conversion never leaves a half-written EPUB at [path]. [abort] removes the
/// part file.
class EpubWriter {
  final String path;
  final RandomAccessFile _f;
  final ZipWriter _zip;
  final _items = <_Item>[];
  final _spine = <String>[];
  final _hrefs = <String>{};
  var _done = false;

  static const opfDir = 'OEBPS';

  EpubWriter._(this.path, this._f) : _zip = ZipWriter(_f) {
    // OCF 3.3 §4.3: `mimetype` first, stored, no extra field.
    _zip.add('mimetype', utf8Bytes('application/epub+zip'), compress: false);
    _zip.add(
      'META-INF/container.xml',
      utf8Bytes(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">\n'
        '<rootfiles><rootfile full-path="$opfDir/content.opf" media-type="application/oebps-package+xml"/></rootfiles>\n'
        '</container>\n',
      ),
    );
  }

  static EpubWriter create(String path) {
    try {
      final f = File('$path.part').openSync(mode: FileMode.write);
      return EpubWriter._(path, f);
    } on FileSystemException catch (e) {
      throw ImportException(
        ImportErrorKind.io,
        'cannot write $path: ${e.message}',
      );
    }
  }

  bool has(String href) => _hrefs.contains(href);

  String _add(
    String href,
    List<int> bytes,
    String mediaType, {
    bool compress = true,
    String? properties,
  }) {
    if (!_hrefs.add(href)) throw StateError('duplicate EPUB item $href');
    final id = 'i${_items.length.toString().padLeft(4, '0')}';
    _items.add(_Item(id, href, mediaType, properties));
    try {
      _zip.add('$opfDir/$href', bytes, compress: compress);
    } on FileSystemException catch (e) {
      throw ImportException(
        ImportErrorKind.io,
        'cannot write $path: ${e.message}',
      );
    }
    return id;
  }

  /// A content document; [inSpine] puts it in reading order.
  void addDocument(
    String href,
    String xhtml, {
    bool inSpine = true,
    String? properties,
  }) {
    final id = _add(
      href,
      utf8Bytes(xhtml),
      'application/xhtml+xml',
      properties: properties,
    );
    if (inSpine) _spine.add(id);
  }

  void addStylesheet(String href, String css) =>
      _add(href, utf8Bytes(css), 'text/css');

  void addSvg(String href, String svg) =>
      _add(href, utf8Bytes(svg), 'image/svg+xml');

  /// An image. Its media type is sniffed; an unknown image type is refused
  /// (returns false) so the manifest never lies about a file.
  bool addImage(String href, Uint8List bytes, {bool cover = false}) {
    final t = sniffImage(bytes);
    if (t == null) return false;
    _add(
      href,
      bytes,
      t.mime,
      compress: false,
      properties: cover ? 'cover-image' : null,
    );
    return true;
  }

  /// Marks an image already added as the cover.
  void markCover(String href) {
    for (final i in _items) {
      if (i.href == href) i.properties = 'cover-image';
    }
  }

  bool get hasCover => _items.any((i) => i.properties == 'cover-image');

  /// Writes nav.xhtml and content.opf, closes, and renames into place.
  /// [identifier] should be stable for the source (its SHA-256).
  String finish({
    required BookMetadata meta,
    required String identifier,
    List<NavPoint> toc = const [],
  }) {
    if (_done) throw StateError('EpubWriter already finished');
    if (_spine.isEmpty) corrupt('the book has no readable content');
    final lang = cleanLanguage(meta.language) ?? 'und';
    final points = toc.isNotEmpty
        ? toc
        : [
            for (final id in _spine)
              NavPoint(
                _spine.length == 1
                    ? meta.title
                    : 'Part ${_spine.indexOf(id) + 1}',
                _items.firstWhere((i) => i.id == id).href,
              ),
          ];
    final nav = xhtmlPage(
      'Contents',
      '<nav epub:type="toc" id="toc">\n<h1>Contents</h1>\n${navList(points)}\n</nav>',
      lang: lang,
    );
    _add(
      'nav.xhtml',
      utf8Bytes(nav),
      'application/xhtml+xml',
      properties: 'nav',
    );

    final m = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8"?>\n')
      ..write(
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" xml:lang="$lang">\n',
      )
      ..write('<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\n')
      ..write(
        '<dc:identifier id="uid">${uuidFromHash(identifier)}</dc:identifier>\n',
      )
      ..write('<dc:title>${esc(meta.title)}</dc:title>\n');
    for (final a in meta.authors) {
      m.write('<dc:creator>${esc(a)}</dc:creator>\n');
    }
    m.write('<dc:language>$lang</dc:language>\n');
    if (meta.publisher != null && meta.publisher!.isNotEmpty) {
      m.write('<dc:publisher>${esc(meta.publisher!)}</dc:publisher>\n');
    }
    if (meta.description != null && meta.description!.isNotEmpty) {
      m.write('<dc:description>${esc(meta.description!)}</dc:description>\n');
    }
    m.write('<meta property="dcterms:modified">2000-01-01T00:00:00Z</meta>\n');
    final cover = _items
        .where((i) => i.properties == 'cover-image')
        .firstOrNull;
    if (cover != null) {
      m.write('<meta name="cover" content="${cover.id}"/>\n'); // EPUB 2 readers
    }
    m.write('</metadata>\n<manifest>\n');
    for (final i in _items) {
      m.write(
        '<item id="${i.id}" href="${esc(_hrefEncode(i.href))}" media-type="${i.mediaType}"'
        '${i.properties == null ? '' : ' properties="${i.properties}"'}/>\n',
      );
    }
    m.write('</manifest>\n<spine>\n');
    for (final id in _spine) {
      m.write('<itemref idref="$id"/>\n');
    }
    m.write('</spine>\n</package>\n');
    try {
      _zip.add('$opfDir/content.opf', utf8Bytes(m.toString()));
      _zip.finish();
      _f.closeSync();
      _done = true;
      // rename replaces an existing file (the same source converted again
      // gives the same bytes, so nothing is lost).
      File('$path.part').renameSync(path);
    } on FileSystemException catch (e) {
      throw ImportException(
        ImportErrorKind.io,
        'cannot write $path: ${e.message}',
      );
    }
    return path;
  }

  /// Closes and removes the part file after a failed conversion.
  void abort() {
    if (_done) return;
    _done = true;
    try {
      _f.closeSync();
    } on FileSystemException {
      // already closed
    }
    try {
      File('$path.part').deleteSync();
    } on FileSystemException {
      // nothing to remove
    }
  }
}

/// Hrefs are written as-is except characters a URL cannot hold bare.
String _hrefEncode(String href) =>
    href.replaceAll('%', '%25').replaceAll(' ', '%20');

/// `urn:uuid:` built from the first 128 bits of a SHA-256 hex string, with
/// the version (8, "custom") and variant bits set, so it is a valid UUID and
/// the same for every conversion of the same source.
String uuidFromHash(String hex) {
  final h = hex.padRight(32, '0').substring(0, 32).split('');
  h[12] = '8';
  h[16] = '89ab'[int.parse(h[16], radix: 16) & 3];
  final s = h.join();
  return 'urn:uuid:${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

/// Nested `<ol>` from (label, href, depth) entries. A depth jump of more
/// than one level is clamped, so a damaged TOC still nests validly.
String navList(List<NavPoint> toc) {
  final b = StringBuffer('<ol>');
  var level = 0;
  var first = true;
  for (final e in toc) {
    var d = e.depth < 0 ? 0 : e.depth;
    if (first) {
      d = 0;
    } else if (d > level + 1) {
      d = level + 1;
    }
    if (!first) {
      if (d == level + 1) {
        b.write('\n<ol>');
        level = d;
      } else {
        b.write('</li>');
        while (level > d) {
          b.write('</ol></li>');
          level--;
        }
      }
    }
    final label = e.label.replaceAll(RegExp(r'\s+'), ' ').trim();
    b.write(
      '\n<li><a href="${esc(_hrefEncode(e.href))}">${esc(label.isEmpty ? '•' : label)}</a>',
    );
    first = false;
  }
  if (!first) {
    b.write('</li>');
    while (level > 0) {
      b.write('</ol></li>');
      level--;
    }
  }
  b.write('\n</ol>');
  return b.toString();
}
