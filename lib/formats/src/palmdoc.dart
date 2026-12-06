import 'dart:typed_data';

import 'bin.dart';
import 'epub_writer.dart';
import 'errors.dart';
import 'model.dart';
import 'pdb.dart';
import 'text/codecs.dart';
import 'txt.dart';

/// PalmDOC book (PDB type TEXtREAd) → EPUB 3 via the TXT pipeline. Record
/// 0: compression u16@0, text length u32@4, record count u16@8.
({BookMetadata meta, List<NavPoint> toc}) palmDocToEpub(
  PdbFile pdb,
  EpubWriter w, {
  required String fallbackTitle,
  required List<String> warnings,
  TextCodec? encoding,
}) {
  final r0 = Bin(pdb.record(0), 'PalmDOC header');
  final compression = r0.u16(0), textLength = r0.u32(4), count = r0.u16(8);
  if (compression == 17480) {
    throw const ImportException(
      ImportErrorKind.unsupportedCompression,
      'PalmDOC uses HUFF/CDIC compression',
      detected: 'palmDoc',
    );
  }
  if (compression != 1 && compression != 2) {
    corrupt(
      'PalmDOC uses unknown compression $compression',
      detected: 'palmDoc',
    );
  }
  if (count == 0) corrupt('PalmDOC has no text records', detected: 'palmDoc');
  if (count >= pdb.count) {
    truncated(
      'PalmDOC lists $count text records; the file holds ${pdb.count - 1}',
      detected: 'palmDoc',
    );
  }
  final cap = textLength * 2 + (1 << 20);
  Iterable<Uint8List> records() sync* {
    var total = 0;
    for (var i = 1; i <= count; i++) {
      final rec = pdb.record(i);
      final text = compression == 2
          ? palmDocDecompress(rec, what: 'PalmDOC record $i')
          : rec;
      total += text.length;
      if (total > cap) {
        corrupt(
          'PalmDOC text decodes past twice its declared $textLength bytes',
        );
      }
      yield text;
    }
  }

  final sample = BytesBuilder(copy: false);
  for (final t in records()) {
    sample.add(t);
    if (sample.length >= 192 * 1024) break;
  }
  return textToEpub(
    records(),
    sample.takeBytes(),
    w,
    fallbackTitle: fallbackTitle,
    warnings: warnings,
    title: pdb.displayName,
    encoding: encoding,
  );
}

/// PalmDOC LZ77 (compression type 2). Spec: MobileRead wiki "PalmDOC".
///   0x00, 0x09..0x7F  a literal byte
///   0x01..0x08        copy the next N bytes literally
///   0x80..0xBF        2-byte back-reference: 11-bit distance, 3-bit length+3
///   0xC0..0xFF        a space, then (byte ^ 0x80)
/// Any stream that breaks these rules throws, rather than decoding to
/// garbage the way a lenient decoder would.
Uint8List palmDocDecompress(Uint8List src, {String what = 'PalmDOC record'}) {
  // Worst case is 5x (a 2-byte pair copies 10 bytes).
  final out = Uint8List(src.length * 5 + 8);
  var o = 0, i = 0;
  final n = src.length;
  while (i < n) {
    final c = src[i++];
    if (c >= 1 && c <= 8) {
      if (i + c > n) {
        corrupt('$what: literal run of $c bytes runs past the end');
      }
      out.setRange(o, o + c, src, i);
      o += c;
      i += c;
    } else if (c < 0x80) {
      out[o++] = c;
    } else if (c < 0xC0) {
      if (i >= n) corrupt('$what: back-reference cut off at the end');
      final pair = ((c << 8) | src[i++]) & 0x3FFF;
      final distance = pair >> 3;
      final length = (pair & 7) + 3;
      if (distance == 0 || distance > o) {
        corrupt('$what: back-reference out of range ($distance > $o)');
      }
      final from = o - distance;
      for (var k = 0; k < length; k++) {
        out[o + k] = out[from + k]; // may overlap the bytes it is writing
      }
      o += length;
    } else {
      out[o++] = 0x20;
      out[o++] = c ^ 0x80;
    }
  }
  return Uint8List.sublistView(out, 0, o);
}
