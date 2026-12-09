import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'epub_writer.dart';
import 'errors.dart';
import 'images.dart';
import 'kf8.dart' show readIndex;
import 'mobi.dart';
import 'model.dart';
import 'xhtml.dart';

/// Where an anchor may go for a `filepos` byte offset: not inside a UTF-8
/// sequence, a tag or an entity (an offset inside one moves back to its start).
int _safePos(Uint8List raw, int t, {required bool utf8Text}) {
  var s = t > raw.length ? raw.length : t;
  if (utf8Text) {
    while (s > 0 && s < raw.length && (raw[s] & 0xC0) == 0x80) {
      s--;
    }
  }
  for (var k = s - 1; k >= 0 && k >= s - 4096; k--) {
    final c = raw[k];
    if (c == 0x3E) break; // '>': not inside a tag
    if (c == 0x3C) {
      s = k; // '<': inside a tag, so the anchor goes before it
      break;
    }
  }
  for (var k = s - 1; k >= 0 && k >= s - 10; k--) {
    final c = raw[k];
    if (c == 0x3B || c == 0x20 || c == 0x3E) {
      break; // ';', space, '>': not in an entity
    }
    if (c == 0x26) {
      s = k; // '&': inside an entity
      break;
    }
  }
  return s;
}

final _pagebreak = RegExp(r'<mbp:pagebreak[^>]*>', caseSensitive: false);

/// Splits a chunk larger than 256 KB after a `</p>` about every 128 KB, so
/// a MOBI without page breaks does not become one huge spine document.
List<String> _splitBig(String chunk) {
  if (chunk.length <= 256 * 1024) return [chunk];
  final out = <String>[];
  var start = 0;
  while (chunk.length - start > 256 * 1024) {
    final cut = chunk.indexOf('</p>', start + 128 * 1024);
    if (cut < 0) break;
    out.add(chunk.substring(start, cut + 4));
    start = cut + 4;
  }
  out.add(chunk.substring(start));
  return out;
}

/// MOBI7 (also DRM-free .azw/.prc) → EPUB 3 into [w]: anchors at every
/// filepos and NCX target, split at `mbp:pagebreak`, each part cleaned to
/// XHTML, `#fpN` links retargeted to the part holding the anchor, images
/// written once each as they are first referenced. Returns the TOC.
List<NavPoint> mobi7ToEpub(
  MobiFile book,
  EpubWriter w, {
  required BookMetadata meta,
}) {
  final h = book.mobi;
  final raw = book.rawText(h);
  final utf8Text = h.encoding == 65001;

  final ncx = <({String label, int pos, int depth})>[];
  if (h.ncxIndex != none32) {
    try {
      final t = readIndex(book, h, h.ncxIndex);
      for (final e in t.entries) {
        final pos = e.tags[1]?.first; // MOBI7 NCX tag 1 = text offset (filepos)
        if (pos == null) continue;
        ncx.add((
          label: t.cncx[e.tags[3]?.first] ?? '',
          pos: pos,
          depth: e.tags[4]?.first ?? 0,
        ));
      }
    } on ImportException catch (e) {
      book.warnings.add('MOBI7 table of contents unreadable (${e.message})');
    }
  }

  final targets = <int>{for (final n in ncx) n.pos};
  final view = latin1.decode(raw); // byte-for-byte, only for finding offsets
  for (final m in RegExp(
    r'''filepos\s*=\s*["']?0*(\d+)''',
    caseSensitive: false,
  ).allMatches(view)) {
    targets.add(int.parse(m.group(1)!));
  }
  final bySafe = SplayTreeMap<int, List<int>>();
  for (final t in targets) {
    if (t > raw.length) continue;
    bySafe.putIfAbsent(_safePos(raw, t, utf8Text: utf8Text), () => []).add(t);
  }
  final withAnchors = BytesBuilder(copy: false);
  var last = 0;
  bySafe.forEach((s, ts) {
    withAnchors.add(Uint8List.sublistView(raw, last, s));
    for (final t in ts..sort()) {
      withAnchors.add(ascii.encode('<a id="fp$t"></a>'));
    }
    last = s;
  });
  withAnchors.add(Uint8List.sublistView(raw, last));
  var html = h.decode(withAnchors.takeBytes());

  final cover = book.coverImage();
  final images = <int, String?>{};
  html = html.replaceAllMapped(
    RegExp(
      r'''\b(?:hi|lo)?recindex\s*=\s*["']?0*(\d+)["']?''',
      caseSensitive: false,
    ),
    (m) {
      final idx = int.parse(m.group(1)!) - 1; // recindex is 1-based
      final href = images.putIfAbsent(idx, () {
        final bytes = book.resource(idx);
        final t = bytes == null ? null : sniffImage(bytes);
        if (t == null) {
          book.warnings.add(
            'image record ${idx + 1} is missing or not an image; dropped',
          );
          return null;
        }
        final href =
            'images/img${(idx + 1).toString().padLeft(5, '0')}.${t.ext}';
        w.addImage(href, bytes!, cover: idx == cover?.$1);
        return href;
      });
      return href == null ? '' : 'src="$href"';
    },
  );
  html = html.replaceAllMapped(
    RegExp(r'''filepos\s*=\s*["']?0*(\d+)["']?''', caseSensitive: false),
    (m) => 'href="#fp${m.group(1)}"',
  );

  final body = html
      .replaceFirst(RegExp(r'^[\s\S]*?<body[^>]*>', caseSensitive: false), '')
      .replaceFirst(RegExp(r'</body>[\s\S]*$', caseSensitive: false), '');
  final chunks = [
    for (final c in body.split(_pagebreak))
      if (c.trim().isNotEmpty) ..._splitBig(c),
  ];
  if (chunks.isEmpty) corrupt('MOBI text has no body content');

  final where = <String, String>{}; // anchor id → file
  final parts = <(String, String)>[];
  for (var i = 0; i < chunks.length; i++) {
    final file = 'part${i.toString().padLeft(4, '0')}.xhtml';
    final x = htmlToXhtmlBody(chunks[i]);
    for (final m in RegExp(r'id="(fp\d+)"').allMatches(x)) {
      where[m.group(1)!] = file;
    }
    parts.add((file, x));
  }
  final lang = cleanLanguage(meta.language) ?? 'und';
  final headingToc = <NavPoint>[];
  final heading = RegExp(r'<h([1-3])[^>]*>([\s\S]*?)</h\1>');
  for (final (file, x) in parts) {
    final linked = x.replaceAllMapped(RegExp(r' href="#(fp\d+)"'), (m) {
      final f = where[m.group(1)];
      return f == null ? '' : ' href="$f#${m.group(1)}"';
    });
    final title = heading
        .firstMatch(linked)
        ?.group(2)
        ?.replaceAll(RegExp('<[^>]+>'), '')
        .trim();
    if (title != null && title.isNotEmpty) {
      headingToc.add(NavPoint(plainText(title), file));
    }
    w.addDocument(
      file,
      xhtmlPage(
        title == null || title.isEmpty ? meta.title : plainText(title),
        linked,
        lang: lang,
      ),
    );
  }
  if (cover != null && !w.hasCover) {
    final href = images[cover.$1];
    if (href != null) {
      w.markCover(href);
    } else {
      w.addImage(
        'images/cover.${sniffImage(cover.$2)!.ext}',
        cover.$2,
        cover: true,
      );
    }
  }
  final toc = [
    for (final n in ncx)
      if (where['fp${n.pos}'] != null)
        NavPoint(n.label, '${where['fp${n.pos}']}#fp${n.pos}', n.depth),
  ];
  return toc.isNotEmpty ? toc : headingToc;
}
