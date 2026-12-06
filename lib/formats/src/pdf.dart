import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

import 'bin.dart';
import 'errors.dart';
import 'file_source.dart';
import 'model.dart';
import 'text/codecs.dart';

/// Pure-Dart PDF inspection: enough of ISO 32000 to check that the file is
/// whole (%%EOF, startxref, a cross-reference table or stream) and read the
/// document information (Title, Author), the encryption flag and the page
/// count. Rendering, and so the cover, is the PDF reader's job.

class PdfRef {
  final int n, g;
  const PdfRef(this.n, this.g);
  @override
  String toString() => '$n $g R';
}

class PdfName {
  final String v;
  const PdfName(this.v);
  @override
  bool operator ==(Object other) => other is PdfName && other.v == v;
  @override
  int get hashCode => v.hashCode;
  @override
  String toString() => '/$v';
}

class _Keyword {
  final String v;
  const _Keyword(this.v);
}

class _NeedMore implements Exception {}

class _Lexer {
  final Uint8List b;
  int p;

  /// True when [b] is a window cut before the end of the file, so running
  /// off its end means "read more", not "corrupt".
  final bool partial;
  _Lexer(this.b, this.p, {this.partial = false});

  Never _eof() => partial
      ? throw _NeedMore()
      : corrupt('PDF object runs past the end of the file', detected: 'pdf');

  static bool _ws(int c) =>
      c == 0 || c == 9 || c == 10 || c == 12 || c == 13 || c == 32;
  static bool _delim(int c) =>
      c == 0x28 ||
      c == 0x29 ||
      c == 0x3C ||
      c == 0x3E ||
      c == 0x5B ||
      c == 0x5D ||
      c == 0x7B ||
      c == 0x7D ||
      c == 0x2F ||
      c == 0x25;

  void skip() {
    while (p < b.length) {
      final c = b[p];
      if (_ws(c)) {
        p++;
      } else if (c == 0x25) {
        while (p < b.length && b[p] != 10 && b[p] != 13) {
          p++;
        }
      } else {
        break;
      }
    }
  }

  String _token() {
    final s = p;
    while (p < b.length && !_ws(b[p]) && !_delim(b[p])) {
      p++;
    }
    if (p == b.length && partial) _eof();
    return String.fromCharCodes(b, s, p);
  }

  int? intToken() {
    skip();
    final save = p;
    if (p >= b.length) _eof();
    final t = _token();
    final v = int.tryParse(t);
    if (v == null) p = save;
    return v;
  }

  String? keyword() {
    skip();
    if (p >= b.length) return null;
    return _token();
  }

  Object? value([int depth = 0]) {
    if (depth > 64) corrupt('PDF object nests too deeply', detected: 'pdf');
    skip();
    if (p >= b.length) _eof();
    final c = b[p];
    if (c == 0x3C) {
      if (p + 1 >= b.length) _eof();
      if (b[p + 1] == 0x3C) {
        p += 2;
        final d = <String, Object?>{};
        for (;;) {
          skip();
          if (p + 1 >= b.length) _eof();
          if (b[p] == 0x3E && b[p + 1] == 0x3E) {
            p += 2;
            return d;
          }
          final k = value(depth + 1);
          if (k is! PdfName) {
            corrupt('PDF dictionary key is not a name', detected: 'pdf');
          }
          d[k.v] = value(depth + 1);
        }
      }
      return _hex();
    }
    if (c == 0x5B) {
      p++;
      final a = <Object?>[];
      for (;;) {
        skip();
        if (p >= b.length) _eof();
        if (b[p] == 0x5D) {
          p++;
          return a;
        }
        a.add(value(depth + 1));
      }
    }
    if (c == 0x28) return _literal();
    if (c == 0x2F) {
      p++;
      final raw = _token();
      return PdfName(
        raw.contains('#')
            ? raw.replaceAllMapped(
                RegExp(r'#([0-9A-Fa-f]{2})'),
                (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
              )
            : raw,
      );
    }
    if (c == 0x29 || c == 0x3E || c == 0x5D || c == 0x7B || c == 0x7D) {
      corrupt(
        'unexpected "${String.fromCharCode(c)}" in a PDF object',
        detected: 'pdf',
      );
    }
    final t = _token();
    if (t.isEmpty) corrupt('empty PDF token', detected: 'pdf');
    final i = int.tryParse(t);
    if (i != null) {
      final save = p;
      try {
        final g = intToken();
        if (g != null && keyword() == 'R') return PdfRef(i, g);
      } on _NeedMore {
        if (partial) rethrow;
      }
      p = save;
      return i;
    }
    final d = double.tryParse(t);
    if (d != null) return d;
    return switch (t) {
      'true' => true,
      'false' => false,
      'null' => null,
      _ => _Keyword(t),
    };
  }

  Uint8List _hex() {
    p++;
    final out = BytesBuilder();
    int? hi;
    for (;;) {
      if (p >= b.length) _eof();
      final c = b[p++];
      if (c == 0x3E) break;
      if (_ws(c)) continue;
      final v = c >= 0x30 && c <= 0x39
          ? c - 0x30
          : (c | 0x20) >= 0x61 && (c | 0x20) <= 0x66
          ? (c | 0x20) - 0x57
          : -1;
      if (v < 0) corrupt('bad character in a PDF hex string', detected: 'pdf');
      if (hi == null) {
        hi = v;
      } else {
        out.addByte(hi * 16 + v);
        hi = null;
      }
    }
    if (hi != null) out.addByte(hi * 16);
    return out.takeBytes();
  }

  Uint8List _literal() {
    p++;
    final out = BytesBuilder();
    var depth = 1;
    for (;;) {
      if (p >= b.length) _eof();
      final c = b[p++];
      if (c == 0x5C) {
        if (p >= b.length) _eof();
        final e = b[p++];
        switch (e) {
          case 0x6E:
            out.addByte(10);
          case 0x72:
            out.addByte(13);
          case 0x74:
            out.addByte(9);
          case 0x62:
            out.addByte(8);
          case 0x66:
            out.addByte(12);
          case 0x0D:
            if (p < b.length && b[p] == 0x0A) p++;
          case 0x0A:
            break;
          default:
            if (e >= 0x30 && e <= 0x37) {
              var v = e - 0x30;
              for (
                var k = 0;
                k < 2 && p < b.length && b[p] >= 0x30 && b[p] <= 0x37;
                k++
              ) {
                v = v * 8 + b[p++] - 0x30;
              }
              out.addByte(v & 0xFF);
            } else {
              out.addByte(e);
            }
        }
      } else if (c == 0x28) {
        depth++;
        out.addByte(c);
      } else if (c == 0x29) {
        if (--depth == 0) break;
        out.addByte(c);
      } else {
        out.addByte(c);
      }
    }
    return out.takeBytes();
  }
}

/// PDFDocEncoding (ISO 32000-1 Annex D) where it differs from Latin-1.
const _pdfDoc = {
  0x18: 0x02D8,
  0x19: 0x02C7,
  0x1A: 0x02C6,
  0x1B: 0x02D9,
  0x1C: 0x02DD,
  0x1D: 0x02DB,
  0x1E: 0x02DA,
  0x1F: 0x02DC,
  0x80: 0x2022,
  0x81: 0x2020,
  0x82: 0x2021,
  0x83: 0x2026,
  0x84: 0x2014,
  0x85: 0x2013,
  0x86: 0x0192,
  0x87: 0x2044,
  0x88: 0x2039,
  0x89: 0x203A,
  0x8A: 0x2212,
  0x8B: 0x2030,
  0x8C: 0x201E,
  0x8D: 0x201C,
  0x8E: 0x201D,
  0x8F: 0x2018,
  0x90: 0x2019,
  0x91: 0x201A,
  0x92: 0x2122,
  0x93: 0xFB01,
  0x94: 0xFB02,
  0x95: 0x0141,
  0x96: 0x0152,
  0x97: 0x0160,
  0x98: 0x0178,
  0x99: 0x017D,
  0x9A: 0x0131,
  0x9B: 0x0142,
  0x9C: 0x0153,
  0x9D: 0x0161,
  0x9E: 0x017E,
  0xA0: 0x20AC,
};

/// A PDF text string: UTF-16BE or UTF-8 with a BOM, else PDFDocEncoding.
String pdfText(Uint8List b) {
  String s;
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    s = utf16be.decodeAll(Uint8List.sublistView(b, 2));
    s = s.replaceAll(RegExp('\u001B[^\u001B]*\u001B'), ''); // language escapes
  } else if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    s = utf8.decode(Uint8List.sublistView(b, 3), allowMalformed: true);
  } else {
    s = String.fromCharCodes([
      for (final c in b) _pdfDoc[c] ?? (c == 0x9F || c == 0xAD ? 0xFFFD : c),
    ]);
  }
  return s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

class _Stream {
  final Map<String, Object?> dict;
  final int dataOffset;
  _Stream(this.dict, this.dataOffset);
}

class PdfFile {
  final FileSource src;
  final List<String> warnings;
  final _offsets = <int, int>{};
  final _compressed = <int, (int, int)>{};
  final _objStmCache = <int, (Uint8List, List<(int, int)>, int)>{};
  Map<String, Object?>? trailer;
  bool repaired = false;

  PdfFile(this.src, this.warnings);

  static const _maxStream = 64 << 20;

  Uint8List _window(int offset, int n) => src.readUpTo(offset, n);

  T _parseAt<T>(int offset, T Function(_Lexer l) f) {
    for (final n in const [64 * 1024, 1 << 20, 16 << 20]) {
      final w = _window(offset, n);
      try {
        return f(_Lexer(w, 0, partial: offset + w.length < src.length));
      } on _NeedMore {
        continue;
      }
    }
    corrupt('PDF object at $offset is too large to parse', detected: 'pdf');
  }

  /// `N G obj <value> [stream]` at [offset].
  Object? objectAt(int offset, {int? expect}) => _parseAt(offset, (l) {
    final n = l.intToken(), g = l.intToken();
    if (n == null || g == null || l.keyword() != 'obj') {
      corrupt('no object at offset $offset', detected: 'pdf');
    }
    if (expect != null && n != expect) {
      corrupt('xref points object $expect at object $n', detected: 'pdf');
    }
    final v = l.value();
    final save = l.p;
    if (v is Map<String, Object?> && l.keyword() == 'stream') {
      if (l.p < l.b.length && l.b[l.p] == 0x0D) l.p++;
      if (l.p < l.b.length && l.b[l.p] == 0x0A) l.p++;
      return _Stream(v, offset + l.p);
    }
    l.p = save;
    return v;
  });

  Object? resolve(Object? v, [int depth = 0]) {
    if (v is! PdfRef) return v;
    if (depth > 16) corrupt('PDF reference chain loops', detected: 'pdf');
    final off = _offsets[v.n];
    if (off != null) return resolve(objectAt(off, expect: v.n), depth + 1);
    final c = _compressed[v.n];
    if (c != null) return resolve(_fromObjStm(c.$1, c.$2), depth + 1);
    return null; // a missing object is null (ISO 32000 7.3.10)
  }

  Uint8List _streamData(_Stream s) {
    final len = resolve(s.dict['Length']);
    if (len is! int || len < 0) {
      corrupt('PDF stream has no usable /Length', detected: 'pdf');
    }
    if (len > _maxStream) tooLarge('PDF stream of $len bytes');
    final raw = src.read(s.dataOffset, len, what: 'PDF stream');
    final f = s.dict['Filter'];
    final filters = f == null ? const [] : (f is List ? f : [f]);
    if (filters.isEmpty) return raw;
    if (filters.length != 1 || filters.first != const PdfName('FlateDecode')) {
      throw ImportException(
        ImportErrorKind.unsupportedCompression,
        'PDF stream filter $filters',
        detected: 'pdf',
      );
    }
    Uint8List out;
    try {
      out = Uint8List.fromList(ZLibDecoder().convert(raw));
    } on FormatException catch (e) {
      corrupt('PDF stream has bad Flate data (${e.message})', detected: 'pdf');
    }
    final parms = resolve(s.dict['DecodeParms']);
    final pred = parms is Map ? resolve(parms['Predictor']) : null;
    if (pred is int && pred >= 10) {
      final cols = parms is Map ? (resolve(parms['Columns']) as int? ?? 1) : 1;
      out = _png(out, cols);
    } else if (pred is int && pred > 1) {
      throw ImportException(
        ImportErrorKind.unsupportedCompression,
        'PDF predictor $pred',
        detected: 'pdf',
      );
    }
    return out;
  }

  static Uint8List _png(Uint8List d, int cols) {
    final row = cols + 1;
    if (cols <= 0 || d.length % row != 0) {
      corrupt(
        'PDF PNG-predicted data does not fit $cols columns',
        detected: 'pdf',
      );
    }
    final rows = d.length ~/ row;
    final out = Uint8List(rows * cols);
    for (var r = 0; r < rows; r++) {
      final t = d[r * row];
      for (var i = 0; i < cols; i++) {
        final x = d[r * row + 1 + i];
        final a = i > 0 ? out[r * cols + i - 1] : 0;
        final b = r > 0 ? out[(r - 1) * cols + i] : 0;
        final c = r > 0 && i > 0 ? out[(r - 1) * cols + i - 1] : 0;
        out[r * cols + i] = switch (t) {
          0 => x,
          1 => x + a,
          2 => x + b,
          3 => x + ((a + b) >> 1),
          4 => x + _paeth(a, b, c),
          _ => corrupt('PDF PNG predictor row type $t', detected: 'pdf'),
        };
      }
    }
    return out;
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c,
        pa = (p - a).abs(),
        pb = (p - b).abs(),
        pc = (p - c).abs();
    return pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
  }

  Object? _fromObjStm(int stm, int index) {
    final cached =
        _objStmCache[stm] ??
        () {
          final off = _offsets[stm];
          if (off == null) {
            corrupt('PDF object stream $stm is missing', detected: 'pdf');
          }
          final s = objectAt(off, expect: stm);
          if (s is! _Stream) {
            corrupt('PDF object $stm is not an object stream', detected: 'pdf');
          }
          final data = _streamData(s);
          final n = resolve(s.dict['N']), first = resolve(s.dict['First']);
          if (n is! int || first is! int || first > data.length) {
            corrupt('PDF object stream $stm has a bad header', detected: 'pdf');
          }
          final l = _Lexer(data, 0);
          final pairs = [
            for (var i = 0; i < n; i++)
              (l.intToken() ?? -1, l.intToken() ?? -1),
          ];
          return _objStmCache[stm] = (data, pairs, first);
        }();
    final (data, pairs, first) = cached;
    if (index < 0 || index >= pairs.length) {
      corrupt('PDF object stream $stm has no entry $index', detected: 'pdf');
    }
    return _Lexer(data, first + pairs[index].$2).value();
  }

  // -------------------------------------------------------------- xref

  void load() {
    final tailStart = src.length > 4096 ? src.length - 4096 : 0;
    final tail = src.readUpTo(tailStart, 4096);
    if (lastIndexOfBytes(tail, '%%EOF'.codeUnits) < 0) {
      truncated(
        'PDF has no %%EOF marker at its end (the file was cut short?)',
        detected: 'pdf',
      );
    }
    final sx = lastIndexOfBytes(tail, 'startxref'.codeUnits);
    try {
      if (sx < 0) corrupt('PDF has no startxref', detected: 'pdf');
      final start = _Lexer(tail, sx + 9).intToken();
      if (start == null || start <= 0 || start >= src.length) {
        corrupt('PDF startxref $start is outside the file', detected: 'pdf');
      }
      _readXrefChain(start);
      if (trailer == null) corrupt('PDF has no trailer', detected: 'pdf');
    } on ImportException catch (e) {
      if (e.kind != ImportErrorKind.corrupt &&
          e.kind != ImportErrorKind.truncated &&
          e.kind != ImportErrorKind.unsupportedCompression) {
        rethrow;
      }
      _offsets.clear();
      _compressed.clear();
      trailer = null;
      _scan();
      repaired = true;
      warnings.add(
        'PDF cross-reference table is damaged (${e.message}); objects were found by scanning',
      );
    }
  }

  void _readXrefChain(int start) {
    final seen = <int>{};
    int? next = start;
    while (next != null && seen.add(next)) {
      if (seen.length > 256) {
        corrupt('PDF xref chain is too long', detected: 'pdf');
      }
      final at = next;
      final isTable = _parseAt(at, (l) {
        l.skip();
        return l.keyword() == 'xref';
      });
      final t = isTable ? _classic(at) : _xrefStream(at);
      trailer ??= t;
      final stm = t['XRefStm'];
      if (isTable && stm is int && !seen.contains(stm)) {
        seen.add(stm);
        _xrefStream(stm);
      }
      final prev = t['Prev'];
      next = prev is int ? prev : null;
    }
  }

  Map<String, Object?> _classic(int at) {
    var pos = at;
    pos += _parseAt(pos, (l) {
      l.skip();
      l.keyword(); // xref
      return l.p;
    });
    for (;;) {
      final (first, count, used) = _parseAt(pos, (l) {
        final first = l.intToken();
        if (first == null) {
          final k = l.keyword();
          if (k != 'trailer') {
            corrupt('PDF xref table has no trailer', detected: 'pdf');
          }
          return (-1, 0, l.p);
        }
        final count = l.intToken();
        if (count == null || count < 0 || count > 10000000) {
          corrupt('bad PDF xref subsection', detected: 'pdf');
        }
        return (first, count, l.p);
      });
      pos += used;
      if (first < 0) break;
      final want =
          count * 20 + 64; // entries are 20 bytes; slack for sloppy writers
      final body = src.read(
        pos,
        want > src.length - pos ? src.length - pos : want,
        what: 'PDF xref table',
      );
      final l = _Lexer(body, 0);
      for (var i = 0; i < count; i++) {
        final off = l.intToken(), gen = l.intToken(), kind = l.keyword();
        if (off == null || gen == null || (kind != 'n' && kind != 'f')) {
          corrupt('bad PDF xref entry ${first + i}', detected: 'pdf');
        }
        if (kind == 'n' &&
            !_offsets.containsKey(first + i) &&
            !_compressed.containsKey(first + i)) {
          _offsets[first + i] = off;
        }
      }
      pos += l.p;
    }
    return _parseAt(pos, (l) {
      final d = l.value();
      if (d is! Map<String, Object?>) {
        corrupt('PDF trailer is not a dictionary', detected: 'pdf');
      }
      return d;
    });
  }

  Map<String, Object?> _xrefStream(int at) {
    final s = objectAt(at);
    if (s is! _Stream || s.dict['Type'] != const PdfName('XRef')) {
      corrupt('PDF startxref points at no xref', detected: 'pdf');
    }
    final w = s.dict['W'];
    if (w is! List ||
        w.length != 3 ||
        w.any((x) => x is! int || x < 0 || x > 8)) {
      corrupt('PDF xref stream has a bad /W', detected: 'pdf');
    }
    final ws = w.cast<int>();
    final size = s.dict['Size'];
    final index = s.dict['Index'] is List
        ? (s.dict['Index'] as List).cast<Object?>()
        : [0, size];
    final data = _streamData(s);
    final rec = ws[0] + ws[1] + ws[2];
    if (rec == 0) corrupt('PDF xref stream has empty records', detected: 'pdf');
    var p = 0;
    int field(int width, int dflt) {
      if (width == 0) return dflt;
      if (p + width > data.length) {
        corrupt('PDF xref stream data is short', detected: 'pdf');
      }
      var v = 0;
      for (var k = 0; k < width; k++) {
        v = v * 256 + data[p++];
      }
      return v;
    }

    for (var i = 0; i + 1 < index.length; i += 2) {
      final first = index[i], count = index[i + 1];
      if (first is! int || count is! int) {
        corrupt('PDF xref stream has a bad /Index', detected: 'pdf');
      }
      for (var k = 0; k < count; k++) {
        final type = field(ws[0], 1), a = field(ws[1], 0), b = field(ws[2], 0);
        final n = first + k;
        if (_offsets.containsKey(n) || _compressed.containsKey(n)) continue;
        if (type == 1) _offsets[n] = a;
        if (type == 2) _compressed[n] = (a, b);
      }
    }
    return s.dict;
  }

  /// Rebuilds the object table by scanning for `N G obj`, as a reader does
  /// for a damaged file; the last definition of an object wins.
  void _scan() {
    final obj = RegExp(r'(?:^|[\r\n\s])(\d{1,10})\s+(\d{1,5})\s+obj\b');
    Map<String, Object?>? lastTrailer;
    int? catalog;
    const chunk = 1 << 20;
    for (var off = 0; off < src.length; off += chunk) {
      final text = latin1.decode(src.readUpTo(off, chunk + 64));
      for (final m in obj.allMatches(text)) {
        final at =
            off +
            m.start +
            (m.group(0)!.length - m.group(0)!.trimLeft().length);
        if (m.start >= chunk) continue; // the overlap belongs to the next chunk
        _offsets[int.parse(m.group(1)!)] = at;
      }
      var t = text.indexOf('trailer');
      while (t >= 0 && t < chunk) {
        try {
          final d = _parseAt(off + t + 7, (l) => l.value());
          if (d is Map<String, Object?>) lastTrailer = d;
        } on ImportException {
          // not a usable trailer
        }
        t = text.indexOf('trailer', t + 7);
      }
      if (catalog == null) {
        final c = RegExp(
          r'(\d{1,10})\s+\d{1,5}\s+obj\s*<<[^>]{0,200}/Type\s*/Catalog',
        ).firstMatch(text);
        if (c != null) catalog = int.parse(c.group(1)!);
      }
    }
    if (lastTrailer == null && catalog == null) {
      corrupt(
        'PDF has no readable cross-reference table, trailer or catalog',
        detected: 'pdf',
      );
    }
    trailer = lastTrailer ?? {'Root': PdfRef(catalog!, 0)};
  }
}

BookMetadata inspectPdf(
  FileSource src, {
  required String fallbackTitle,
  required List<String> warnings,
}) {
  final pdf = PdfFile(src, warnings)..load();
  final t = pdf.trailer!;
  String? title;
  final authors = <String>[];
  if (t['Encrypt'] != null) {
    warnings.add(
      'PDF is encrypted; its title and author cannot be read without decrypting',
    );
  } else {
    final info = _safe(() => pdf.resolve(t['Info']));
    if (info is Map<String, Object?>) {
      final ti = _safe(() => pdf.resolve(info['Title'])),
          au = _safe(() => pdf.resolve(info['Author']));
      if (ti is Uint8List) title = pdfText(ti);
      if (au is Uint8List) {
        final a = pdfText(au);
        if (a.isNotEmpty) authors.add(a);
      }
    }
  }
  int? pages;
  final root = _safe(() => pdf.resolve(t['Root']));
  if (root is! Map<String, Object?>) {
    if (!pdf.repaired) corrupt('PDF has no document catalog', detected: 'pdf');
  } else {
    final p = _safe(() => pdf.resolve(root['Pages']));
    if (p is Map<String, Object?>) {
      final c = _safe(() => pdf.resolve(p['Count']));
      if (c is int && c >= 0) pages = c;
    }
  }
  if (pages == 0) corrupt('PDF has no pages', detected: 'pdf');
  return BookMetadata(
    title: title == null || title.isEmpty ? fallbackTitle : title,
    authors: authors,
    pageCount: pages,
  );
}

/// Metadata is best-effort: a damaged Info object costs the title, not the book.
Object? _safe(Object? Function() f) {
  try {
    return f();
  } on ImportException catch (e) {
    if (e.kind == ImportErrorKind.io) rethrow;
    return null;
  }
}
