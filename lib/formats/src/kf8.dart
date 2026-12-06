import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'bin.dart';
import 'epub_reader.dart' show resolveHref;
import 'epub_writer.dart';
import 'errors.dart';
import 'images.dart';
import 'mobi.dart';
import 'model.dart';
import 'xhtml.dart';

/// One INDX table: entries of (name, tag → values) plus the CNCX strings.
/// Layout: MobileRead wiki "MOBI" § INDX/TAGX; the loop follows foliate-js (MIT).
class IndexTable {
  final List<({String name, Map<int, List<int>> tags})> entries;
  final Map<int, String> cncx;
  IndexTable(this.entries, this.cncx);
}

int _bitsSet(int x) {
  var n = 0;
  for (; x != 0; x &= x - 1) {
    n++;
  }
  return n;
}

int _trailingZeros(int x) {
  if (x == 0) return 0;
  var n = 0;
  while (x & 1 == 0) {
    x >>= 1;
    n++;
  }
  return n;
}

IndexTable readIndex(MobiFile book, MobiHeader h, int indxRel) {
  if (indxRel == none32) corrupt('index record is absent');
  final pdb = book.pdb;
  final base = h.recordBase + indxRel;
  final r0 = Bin(pdb.record(base), 'INDX header (record $base)');
  if (r0.asciiOr(0, 4) != 'INDX') corrupt('record $base is not an INDX header');
  final headerLen = r0.u32(4);
  final numRecords = r0.u32(24);
  final encoding = r0.u32(28);
  final numCncx = r0.u32Or(52, 0);
  if (numRecords > 4096 || numCncx > 4096) {
    corrupt('INDX at record $base claims $numRecords records / $numCncx CNCX');
  }
  String dec(Uint8List b) => encoding == 65001
      ? utf8.decode(b, allowMalformed: true)
      : latin1.decode(b);

  if (headerLen >= r0.length) {
    corrupt('INDX at record $base: TAGX offset past the record');
  }
  final tagx = Bin(
    r0.view(headerLen, r0.length - headerLen),
    'TAGX (record $base)',
  );
  if (tagx.asciiOr(0, 4) != 'TAGX') corrupt('INDX at record $base has no TAGX');
  final tagxLen = tagx.u32(4);
  final controlBytes = tagx.u32(8);
  final tagTable = [
    for (var p = 12; p + 4 <= tagxLen && p + 4 <= tagx.length; p += 4)
      (tagx.u8(p), tagx.u8(p + 1), tagx.u8(p + 2), tagx.u8(p + 3)),
  ];

  final cncx = <int, String>{};
  for (var i = 0; i < numCncx; i++) {
    final rec = pdb.record(base + numRecords + 1 + i);
    var pos = 0;
    while (pos < rec.length) {
      final at = pos;
      final v = varLenForward(rec, pos);
      if (v.length == 0) break;
      pos += v.length;
      if (pos + v.value > rec.length) break;
      cncx[i * 0x10000 + at] = dec(
        Uint8List.sublistView(rec, pos, pos + v.value),
      );
      pos += v.value;
    }
  }

  final entries = <({String name, Map<int, List<int>> tags})>[];
  for (var i = 0; i < numRecords; i++) {
    final rec = Bin(
      pdb.record(base + 1 + i),
      'INDX entries (record ${base + 1 + i})',
    );
    if (rec.asciiOr(0, 4) != 'INDX') {
      corrupt('record ${base + 1 + i} is not an INDX entry record');
    }
    final idxt = rec.u32(20);
    final count = rec.u32(24);
    if (count > 65535) {
      corrupt('INDX record ${base + 1 + i} claims $count entries');
    }
    for (var j = 0; j < count; j++) {
      final off = rec.u16(idxt + 4 + 2 * j);
      final nameLen = rec.u8(off);
      final name = latin1.decode(rec.view(off + 1, nameLen));
      final start = off + 1 + nameLen;
      var ctrlIndex = 0;
      var pos = start + controlBytes;
      final pending =
          <(int, int?, int?, int)>[]; // tag, valueCount, valueBytes, numValues
      for (final (tag, numValues, mask, end) in tagTable) {
        if (end & 1 != 0) {
          ctrlIndex++;
          continue;
        }
        final value = rec.u8(start + ctrlIndex) & mask;
        if (value == mask) {
          if (_bitsSet(mask) > 1) {
            final v = varLenForward(rec.b, pos);
            pending.add((tag, null, v.value, numValues));
            pos += v.length;
          } else {
            pending.add((tag, 1, null, numValues));
          }
        } else {
          pending.add((tag, value >> _trailingZeros(mask), null, numValues));
        }
      }
      final tags = <int, List<int>>{};
      for (final (tag, valueCount, valueBytes, numValues) in pending) {
        final values = <int>[];
        if (valueCount != null) {
          for (var k = 0; k < valueCount * numValues; k++) {
            final v = varLenForward(rec.b, pos);
            if (v.length == 0) {
              corrupt('INDX entry "$name" runs past its record');
            }
            values.add(v.value);
            pos += v.length;
          }
        } else {
          var consumed = 0;
          while (consumed < valueBytes!) {
            final v = varLenForward(rec.b, pos);
            if (v.length == 0) {
              corrupt('INDX entry "$name" runs past its record');
            }
            values.add(v.value);
            pos += v.length;
            consumed += v.length;
          }
        }
        if (values.isNotEmpty) tags[tag] = values;
      }
      entries.add((name: name, tags: tags));
    }
  }
  return IndexTable(entries, cncx);
}

typedef Frag = ({int insertOffset, int fid, int offset, int length});

class Kf8Section {
  final int skelOffset, skelLength;
  final List<Frag> frags;
  Kf8Section(this.skelOffset, this.skelLength, this.frags);
  int get length => skelLength + frags.fold(0, (a, f) => a + f.length);
}

/// KF8 (AZW3) → reconstructed XHTML parts, flows (CSS/SVG), resources and
/// TOC, written into an [EpubWriter].
class Kf8Book {
  final MobiFile book;
  final MobiHeader h;
  late final Uint8List raw;
  late final List<(int, int)> flows; // FDST [start, end) per flow
  late final List<Kf8Section> sections;
  final List<String> warnings = [];

  Kf8Book(this.book) : h = book.kf8! {
    raw = book.rawText(h);
    flows = _readFdst();
    final skel = readIndex(book, h, h.skelIndex);
    final frag = readIndex(book, h, h.fragIndex);
    final fragTable = <Frag>[];
    for (final e in frag.entries) {
      final pos = e.tags[6];
      final insert = int.tryParse(e.name);
      if (pos == null || pos.length < 2 || insert == null) {
        corrupt('KF8 FRAG entry "${e.name}" lacks its position');
      }
      fragTable.add((
        insertOffset: insert,
        fid: e.tags[4]?.first ?? -1,
        offset: pos[0],
        length: pos[1],
      ));
    }
    sections = [];
    var f = 0;
    for (final e in skel.entries) {
      final numFrag = e.tags[1]?.first;
      final pos = e.tags[6];
      if (numFrag == null || pos == null || pos.length < 2) {
        corrupt('KF8 SKEL entry "${e.name}" lacks its fields');
      }
      if (f + numFrag > fragTable.length) {
        corrupt('KF8 SKEL needs more fragments than FRAG holds');
      }
      final s = Kf8Section(pos[0], pos[1], fragTable.sublist(f, f + numFrag));
      if (s.skelOffset + s.length > raw.length) {
        corrupt('KF8 part ${sections.length} runs past the text');
      }
      sections.add(s);
      f += numFrag;
    }
    if (sections.isEmpty) corrupt('KF8 has no parts');
  }

  List<(int, int)> _readFdst() {
    if (h.fdst == none32 || h.fdst == 0) return [(0, raw.length)];
    final r = Bin(book.pdb.record(h.recordBase + h.fdst), 'FDST');
    if (r.asciiOr(0, 4) != 'FDST') return [(0, raw.length)];
    final n = r.u32(8);
    if (n > 4096) corrupt('FDST claims $n flows');
    final out = <(int, int)>[];
    for (var i = 0; i < n; i++) {
      final s = r.u32(12 + i * 8), e = r.u32(16 + i * 8);
      if (s > e || e > raw.length) {
        corrupt('FDST flow $i ($s..$e) lies outside the text (${raw.length})');
      }
      out.add((s, e));
    }
    return out.isEmpty ? [(0, raw.length)] : out;
  }

  /// Skeleton with its fragments spliced in (foliate-js loadText).
  String partHtml(int i) {
    final s = sections[i];
    final chunk = Uint8List.sublistView(
      raw,
      s.skelOffset,
      s.skelOffset + s.length,
    );
    var skeleton = Uint8List.fromList(
      Uint8List.sublistView(chunk, 0, s.skelLength),
    );
    var fragStart = s.skelLength;
    for (final fr in s.frags) {
      final insert = fr.insertOffset - s.skelOffset;
      if (insert < 0 ||
          insert > skeleton.length ||
          fragStart + fr.length > chunk.length) {
        corrupt(
          'KF8 part $i: fragment insert point $insert lies outside its skeleton',
        );
      }
      final piece = Uint8List.sublistView(
        chunk,
        fragStart,
        fragStart + fr.length,
      );
      skeleton =
          (BytesBuilder(copy: false)
                ..add(Uint8List.sublistView(skeleton, 0, insert))
                ..add(piece)
                ..add(Uint8List.sublistView(skeleton, insert)))
              .takeBytes();
      fragStart += fr.length;
    }
    return h.decode(skeleton);
  }

  String flowText(int i) =>
      h.decode(Uint8List.sublistView(raw, flows[i].$1, flows[i].$2));

  static int b32(String s) => int.parse(s, radix: 32);

  static String partName(int i) => 'part${i.toString().padLeft(4, '0')}.xhtml';

  /// kindle:pos:fid:XXXX:off:YYYYYYYYYY → part file + #id (the first id at
  /// or after the offset; `aid` attributes become `aid-N` ids, see [_aidToId]).
  String? resolvePos(int fid, int off) {
    for (var i = 0; i < sections.length; i++) {
      for (final x in sections[i].frags) {
        if (x.fid != fid) continue;
        final s = sections[i];
        final fragAbs = s.skelOffset + s.skelLength + x.offset;
        final from = fragAbs + off;
        if (from < 0 || from > raw.length) return partName(i);
        final to = (fragAbs + x.length).clamp(from, raw.length);
        final text = h.decode(Uint8List.sublistView(raw, from, to));
        final m = RegExp(r'''\s(?:id|name|aid)=['"]''').firstMatch(text);
        if (m == null) return partName(i);
        // The whole tag holding that attribute: its id wins over its aid,
        // because _aidToId drops the aid of an element that has an id.
        final lt = text.lastIndexOf('<', m.start),
            gt = text.indexOf('>', m.start);
        final tag = text.substring(
          lt < 0 ? 0 : lt,
          gt < 0 ? text.length : gt + 1,
        );
        String? attr(String n) =>
            RegExp('\\s$n=[\'"]([^\'"]+)[\'"]').firstMatch(tag)?.group(1);
        final id = attr('id');
        if (id != null) return '${partName(i)}#$id';
        final aid = attr('aid');
        if (aid != null) return '${partName(i)}#aid-$aid';
        final name = attr('name');
        return name == null ? partName(i) : '${partName(i)}#$name';
      }
    }
    return null;
  }

  List<NavPoint> toc() {
    if (h.ncxIndex == none32) return [];
    final ncx = readIndex(book, h, h.ncxIndex);
    return [
      for (final e in ncx.entries)
        NavPoint(
          ncx.cncx[e.tags[3]?.first] ?? '',
          (e.tags[6] != null && e.tags[6]!.length >= 2
                  ? resolvePos(e.tags[6]![0], e.tags[6]![1])
                  : null) ??
              partName(0),
          e.tags[4]?.first ?? 0,
        ),
    ];
  }
}

const _missing = 'arcana-missing-resource';
final _embedRe = RegExp(r'kindle:embed:([0-9A-Va-v]{4})(\?mime=[^"\x27)\s]*)?');
final _flowRe = RegExp(r'kindle:flow:([0-9A-Va-v]{4})(\?mime=([^"\x27)\s]*))?');
final _posRe = RegExp(r'kindle:pos:fid:([0-9A-Va-v]{4}):off:([0-9A-Va-v]{10})');
final _fontFace = RegExp(r'@font-face\s*\{[^}]*\}', caseSensitive: false);

/// Rewrites kindle: URIs and turns `aid` attributes into ids. Images are
/// written the first time they are referenced, so resources stream from disk
/// one at a time. A reference to a missing or non-image resource (fonts are
/// not decoded) is removed rather than left pointing at nothing.
class _Rewriter {
  final Kf8Book kf8;
  final EpubWriter w;
  final Map<int, String?> images =
      {}; // embed index → href, or null if unusable
  final Map<int, String?> flowNames = {};
  int? coverIndex;

  _Rewriter(this.kf8, this.w, this.coverIndex);

  String? image(int idx) => images.putIfAbsent(idx, () {
    final bytes = kf8.book.resource(idx);
    if (bytes == null) return null;
    final t = sniffImage(bytes);
    if (t == null) {
      final kind = bytes.length >= 4 ? String.fromCharCodes(bytes, 0, 4) : '?';
      kf8.warnings.add(
        'resource $idx is not an image ($kind); its references were removed',
      );
      return null;
    }
    final href = 'images/img${idx.toString().padLeft(5, '0')}.${t.ext}';
    w.addImage(href, bytes, cover: idx == coverIndex);
    return href;
  });

  String? flow(int idx, String? mime) => flowNames.putIfAbsent(idx, () {
    if (idx <= 0 || idx >= kf8.flows.length) return null;
    final text = kf8.flowText(idx);
    final svg =
        mime == 'image/svg+xml' ||
        (mime == null && text.trimLeft().startsWith(RegExp(r'<(\?xml|svg)')));
    final href =
        'flows/flow${idx.toString().padLeft(3, '0')}.${svg ? 'svg' : 'css'}';
    final body = rewrite(text, prefix: '../');
    if (svg) {
      w.addSvg(href, body);
    } else {
      w.addStylesheet(href, _cleanCss(body));
    }
    return href;
  });

  /// With [inlineSvg] (a content part, where [prefix] is empty), an `<img>`
  /// whose src is a `kindle:flow:` reference to an SVG flow is replaced by
  /// that flow's markup: an SVG loaded through `<img>` never loads the image
  /// it draws. A flow that is out of range or not SVG is left to the
  /// references below.
  String rewrite(
    String s, {
    String prefix = '',
    bool inlineSvg = false,
    String title = '',
  }) {
    if (inlineSvg) {
      s = s.replaceAllMapped(
        _tagRe,
        (m) => _inlineSvgFlow(m.group(0)!, title) ?? m.group(0)!,
      );
    }
    var t = s.replaceAllMapped(_embedRe, (m) {
      final href = image(Kf8Book.b32(m.group(1)!) - 1); // 1-based
      return href == null ? _missing : '$prefix$href';
    });
    t = t.replaceAllMapped(_flowRe, (m) {
      final href = flow(Kf8Book.b32(m.group(1)!), m.group(3));
      return href == null ? _missing : '$prefix$href';
    });
    t = t.replaceAllMapped(_posRe, (m) {
      final target =
          kf8.resolvePos(Kf8Book.b32(m.group(1)!), Kf8Book.b32(m.group(2)!)) ??
          Kf8Book.partName(0);
      return prefix.isEmpty ? target : '$prefix$target';
    });
    return t;
  }

  String? _inlineSvgFlow(String tag, String title) {
    if (!_imgTagRe.hasMatch(tag)) return null;
    final src = _attr(tag, 'src');
    final ref = src == null ? null : _flowRe.firstMatch(src);
    if (ref == null) return null;
    final idx = Kf8Book.b32(ref.group(1)!), mime = ref.group(3);
    if (idx <= 0 || idx >= kf8.flows.length) return null;
    final text = kf8.flowText(idx);
    final svg =
        mime == 'image/svg+xml' ||
        (mime == null && text.trimLeft().startsWith(RegExp(r'<(\?xml|svg)')));
    if (!svg) return null;
    final cover =
        coverIndex != null &&
        _embedRe
            .allMatches(text)
            .any((e) => Kf8Book.b32(e.group(1)!) - 1 == coverIndex);
    final markup = rewrite(text);
    // An image that cannot be used would leave a dangling href: leave the tag.
    if (markup.contains(_missing)) return null;
    return svgReplacement(tag, markup, isCover: cover, title: title);
  }

  static String _cleanCss(String css) {
    if (!css.contains(_missing)) return css;
    final noFonts = css.replaceAllMapped(
      _fontFace,
      (m) => m.group(0)!.contains(_missing) ? '' : m.group(0)!,
    );
    return noFonts.replaceAll(RegExp('url\\([\'"]?$_missing[\'"]?\\)'), 'none');
  }
}

final _tagRe = RegExp(r'<[A-Za-z][^<>]*>');
final _aidRe = RegExp(r'''\said=(['"])([^'"]*)\1''');
final _imgTagRe = RegExp(r'^<img\b', caseSensitive: false);
final _svgRootRe = RegExp(r'''<svg(?=[\s/>])(?:[^>"']|"[^"]*"|'[^']*')*>''');
final _svgNoise = RegExp(
  r'<\?[\s\S]*?\?>|<!--[\s\S]*?-->|<!DOCTYPE[^>\[]*(?:\[[\s\S]*?\])?\s*>',
  caseSensitive: false,
);
final _a11yAttrRe = RegExp(
  r'''\s(?:role|aria-label|aria-hidden)\s*=\s*(?:"[^"]*"|'[^']*')''',
);
final _inlineSvgRe = RegExp(r'<svg[\s/>]');

/// The value of attribute [name] in [tag] as written (still escaped), or null.
String? _attr(String tag, String name) {
  final m = RegExp(
    '\\s$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')',
    caseSensitive: false,
  ).firstMatch(tag);
  return m == null ? null : (m.group(1) ?? m.group(2));
}

String _unesc(String s) => s.replaceAllMapped(
  RegExp(r'&(#x[0-9A-Fa-f]+|#[0-9]+|amp|lt|gt|quot|apos);'),
  (m) {
    final e = m.group(1)!;
    if (e[0] != '#') {
      return const {
        'amp': '&',
        'lt': '<',
        'gt': '>',
        'quot': '"',
        'apos': "'",
      }[e]!;
    }
    final c = int.tryParse(
      e.substring(e[1] == 'x' ? 2 : 1),
      radix: e[1] == 'x' ? 16 : 10,
    );
    return c == null || c <= 0 || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)
        ? m.group(0)!
        : String.fromCharCode(c);
  },
);

/// The markup that replaces [imgTag] when its SVG flow ([svg], its `kindle:`
/// URIs already rewritten) goes inline: the root `<svg>` alone (prolog,
/// DOCTYPE, comments and `svg:` prefixes dropped), keeping its own viewBox and
/// sizing, with the tag's `id`/`aid` carried over when the root has none and an
/// accessible name: `alt` when non-empty, else the book [title] for the cover
/// image ([isCover]), else hidden from assistive technology. Null when [svg]
/// has no root element, so the caller leaves the tag alone.
String? svgReplacement(
  String imgTag,
  String svg, {
  required bool isCover,
  required String title,
}) {
  final s = svg
      .replaceAll(_svgNoise, '')
      .replaceAllMapped(RegExp(r'<(/?)svg:'), (m) => '<${m.group(1)}');
  final root = _svgRootRe.firstMatch(s);
  if (root == null) return null;
  final open = root.group(0)!;
  final selfClose = open.endsWith('/>');
  final end = selfClose ? root.end : s.lastIndexOf('</svg>') + '</svg>'.length;
  if (end < root.end) return null;
  var head = open
      .substring(0, open.length - (selfClose ? 2 : 1))
      .replaceAll(_a11yAttrRe, '')
      .trimRight();
  if (!RegExp(r'\sxmlns\s*=').hasMatch(head)) {
    head += ' xmlns="http://www.w3.org/2000/svg"';
  }
  for (final a in const ['id', 'aid']) {
    final v = _attr(imgTag, a);
    if (v != null && _attr(head, a) == null) {
      head += ' $a="${v.replaceAll('"', '&quot;')}"';
    }
  }
  final alt = _attr(imgTag, 'alt');
  final label = (alt != null ? _unesc(alt) : (isCover ? title : '')).trim();
  head += label.isEmpty
      ? ' aria-hidden="true"'
      : ' role="img" aria-label="${esc(label)}"';
  return '$head${selfClose ? '/>' : '>'}${s.substring(root.end, selfClose ? root.end : end)}';
}

/// KF8 marks every element with `aid="N"`, which is not valid EPUB. An
/// element with no id gets `id="aid-N"` (so kindle:pos links still land),
/// and the aid is removed everywhere.
String _aidToId(String html) => html.replaceAllMapped(_tagRe, (m) {
  final tag = m.group(0)!;
  final aid = _aidRe.firstMatch(tag);
  if (aid == null) return tag;
  final hasId = RegExp(r'''\sid=['"]''').hasMatch(tag);
  return tag.replaceFirst(_aidRe, hasId ? '' : ' id="aid-${aid.group(2)}"');
});

final _refAttrRe = RegExp(
  r'''\s(href|src)\s*=\s*(['"])([^'"]*)\2''',
  caseSensitive: false,
);
final _schemeRe = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');

/// References that lead nowhere inside the book: a kindle: URI whose target
/// was unusable ([_missing]), and the source-relative hrefs kindlegen leaves
/// behind (`cover.jpg`, `page-template.xpgt`) that were never in the KF8.
/// A dangling `<img>` or `<link>` is removed; an `<a>` keeps its text and
/// loses the href. External URLs and fragment-only links are kept.
String _dropDangling(String html, bool Function(String path) exists) => html
    .replaceAllMapped(_tagRe, (m) {
      final tag = m.group(0)!;
      if (!tag.contains('=')) return tag;
      final name = RegExp(r'^<([A-Za-z][A-Za-z0-9:-]*)')
          .firstMatch(tag)!
          .group(1)!
          .toLowerCase();
      var out = tag;
      for (final a in _refAttrRe.allMatches(tag)) {
        final v = a.group(3)!.trim();
        final dangling =
            v.contains(_missing) ||
            (v.isNotEmpty &&
                !v.startsWith('#') &&
                !_schemeRe.hasMatch(v) &&
                !exists(resolveHref('', v)));
        if (!dangling) continue;
        if (name == 'img' || name == 'link') return '';
        out = out.replaceFirst(a.group(0)!, '');
      }
      return out;
    })
    .replaceAll(RegExp('url\\([\'"]?$_missing[\'"]?\\)'), 'none')
    .replaceAll(_missing, '');

/// KF8 → EPUB 3 into [w]. Returns the TOC; warnings go on the book.
List<NavPoint> kf8ToEpub(
  MobiFile book,
  EpubWriter w, {
  required BookMetadata meta,
}) {
  final kf8 = Kf8Book(book);
  final cover = book.coverImage();
  final rw = _Rewriter(kf8, w, cover?.$1);
  final lang = cleanLanguage(meta.language) ?? 'und';
  final parts = {
    for (var i = 0; i < kf8.sections.length; i++) Kf8Book.partName(i),
  };
  bool exists(String p) => parts.contains(p) || w.has(p);
  final docs = <String>[];
  for (var i = 0; i < kf8.sections.length; i++) {
    var part = _dropDangling(
      _aidToId(rw.rewrite(kf8.partHtml(i), inlineSvg: true, title: meta.title)),
      exists,
    );
    try {
      XmlDocument.parse(part);
    } on XmlException catch (e) {
      // Not well-formed after the splice: rebuild it from the body through
      // the html5 parser, keeping its stylesheets.
      kf8.warnings.add(
        '${Kf8Book.partName(i)} was not well-formed XML (${e.message}); rebuilt from HTML',
      );
      final css = [
        for (final m in RegExp(
          r'''<link[^>]+href=['"]([^'"]+\.css)['"]''',
        ).allMatches(part))
          m.group(1)!,
      ];
      final body =
          RegExp(
            r'<body[^>]*>([\s\S]*?)(</body>|$)',
            caseSensitive: false,
          ).firstMatch(part)?.group(1) ??
          part;
      part = xhtmlPage(meta.title, htmlToXhtmlBody(body), lang: lang, css: css);
    }
    docs.add(part);
  }
  // Every part is known now. A link whose fragment names no id in its target
  // part (a kindle:pos offset that lands on a name= anchor, a damaged book)
  // falls back to the start of that part rather than dangling.
  final ids = [for (final d in docs) _idsOf(d)];
  String fix(String href, int self) {
    final hash = href.indexOf('#');
    if (hash < 0) return href;
    final file = href.substring(0, hash);
    final target = file.isEmpty ? self : _partIndex(file);
    if (target == null || target < 0 || target >= docs.length) return href;
    return ids[target].contains(href.substring(hash + 1))
        ? href
        : Kf8Book.partName(target);
  }

  for (var i = 0; i < docs.length; i++) {
    final doc = _mapLinks(docs[i], (href) => fix(href, i));
    // EPUB 3: a content document with an inline <svg> declares `svg`.
    w.addDocument(
      Kf8Book.partName(i),
      doc,
      properties: _inlineSvgRe.hasMatch(doc) ? 'svg' : null,
    );
  }
  if (cover != null && !w.hasCover) {
    final href = rw.images[cover.$1];
    if (href != null) {
      w.markCover(href);
    } else {
      final t = sniffImage(cover.$2)!;
      w.addImage('images/cover.${t.ext}', cover.$2, cover: true);
    }
  }
  List<NavPoint> toc;
  try {
    toc = [
      for (final p in kf8.toc()) NavPoint(p.label, fix(p.href, -1), p.depth),
    ];
  } on ImportException catch (e) {
    kf8.warnings.add('KF8 table of contents unreadable (${e.message})');
    toc = [];
  }
  book.warnings.addAll(kf8.warnings);
  return toc;
}

final _idAttrRe = RegExp(r'''\sid\s*=\s*(['"])([^'"]*)\1''');
final _hrefAttrRe = RegExp(r'''(\shref\s*=\s*)(['"])([^'"]*)\2''');

Set<String> _idsOf(String doc) => {
  for (final t in _tagRe.allMatches(doc))
    if (_idAttrRe.firstMatch(t.group(0)!) case final m?) m.group(2)!,
};

int? _partIndex(String file) {
  final m = RegExp(r'^part(\d{4})\.xhtml$').firstMatch(file);
  return m == null ? null : int.parse(m.group(1)!);
}

/// [doc] with the href of every `<a>` passed through [f].
String _mapLinks(String doc, String Function(String href) f) =>
    doc.replaceAllMapped(_tagRe, (t) {
      final tag = t.group(0)!;
      if (!RegExp(r'^<a\s', caseSensitive: false).hasMatch(tag)) return tag;
      return tag.replaceFirstMapped(
        _hrefAttrRe,
        (m) => '${m.group(1)}${m.group(2)}${f(m.group(3)!)}${m.group(2)}',
      );
    });
