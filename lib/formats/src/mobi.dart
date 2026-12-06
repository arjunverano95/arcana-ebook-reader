import 'dart:typed_data';

import 'bin.dart';
import 'errors.dart';
import 'images.dart';
import 'model.dart';
import 'palmdoc.dart';
import 'pdb.dart';
import 'text/codecs.dart';
import 'xhtml.dart';

const none32 = 0xFFFFFFFF;

/// One MOBI header: record 0 of a MOBI7 book, or the KF8 record 0. Field
/// offsets from the MobileRead wiki "MOBI" page; KF8 fields (FDST 192, FRAG
/// 248, SKEL 252, guide 260) as foliate-js (MIT) reads them.
class MobiHeader {
  final int recordBase; // record index of this header's record 0
  final int compression, textLength, textRecordCount, encryption;
  final int headerLength, mobiType, encoding, version;
  final String fullName;
  final int locale,
      firstResource,
      huffRecord,
      huffCount,
      exthFlags,
      trailingFlags;
  final int ncxIndex, fdst, fragIndex, skelIndex, guideIndex;
  final Map<int, List<Uint8List>> exth;
  final TextCodec codec;

  MobiHeader._({
    required this.recordBase,
    required this.compression,
    required this.textLength,
    required this.textRecordCount,
    required this.encryption,
    required this.headerLength,
    required this.mobiType,
    required this.encoding,
    required this.version,
    required this.fullName,
    required this.locale,
    required this.firstResource,
    required this.huffRecord,
    required this.huffCount,
    required this.exthFlags,
    required this.trailingFlags,
    required this.ncxIndex,
    required this.fdst,
    required this.fragIndex,
    required this.skelIndex,
    required this.guideIndex,
    required this.exth,
    required this.codec,
  });

  static MobiHeader parse(Uint8List rec, int base) {
    final r = Bin(rec, 'MOBI header (record $base)');
    if (r.asciiOr(16, 4) != 'MOBI') corrupt('record $base has no MOBI header');
    final headerLength = r.u32(20);
    if (headerLength < 0x18 || 16 + headerLength > rec.length) {
      corrupt('MOBI header length $headerLength does not fit record $base');
    }
    final encoding = r.u32(28);
    final codec = codecForCodePage(encoding);
    final exth = <int, List<Uint8List>>{};
    final exthFlags = r.u32Or(0x80, 0);
    if (exthFlags & 0x40 != 0) {
      final e = 16 + headerLength;
      if (r.asciiOr(e, 4) == 'EXTH') {
        final count = r.u32(e + 8);
        var p = e + 12;
        for (var i = 0; i < count && p + 8 <= rec.length; i++) {
          final type = r.u32(p), len = r.u32(p + 4);
          if (len < 8 || p + len > rec.length) {
            break; // a damaged EXTH ends the list; the book still opens
          }
          exth.putIfAbsent(type, () => []).add(r.view(p + 8, len - 8));
          p += len;
        }
      }
    }
    var fullName = '';
    final nameOff = r.u32Or(84, 0), nameLen = r.u32Or(88, 0);
    if (nameLen > 0 && nameOff + nameLen <= rec.length) {
      fullName = codec.decodeAll(r.view(nameOff, nameLen)).trim();
    }
    return MobiHeader._(
      recordBase: base,
      compression: r.u16(0),
      textLength: r.u32(4),
      textRecordCount: r.u16(8),
      encryption: r.u16(12),
      headerLength: headerLength,
      mobiType: r.u32(24),
      encoding: encoding,
      version: r.u32Or(36, 0),
      fullName: fullName,
      locale: r.u32Or(92, 0),
      firstResource: r.u32Or(108),
      huffRecord: r.u32Or(112),
      huffCount: r.u32Or(116),
      exthFlags: exthFlags,
      trailingFlags: headerLength >= 0xE4 ? r.u16(0xF2) : 0,
      ncxIndex: r.u32Or(244),
      fdst: r.u32Or(192),
      fragIndex: r.u32Or(248),
      skelIndex: r.u32Or(252),
      guideIndex: r.u32Or(260),
      exth: exth,
      codec: codec,
    );
  }

  String? exthString(int type) {
    final v = exth[type];
    if (v == null || v.isEmpty) return null;
    final s = codec.decodeAll(v.first).trim();
    return s.isEmpty ? null : s;
  }

  List<String> exthStrings(int type) => [
    for (final v in exth[type] ?? const <Uint8List>[])
      codec.decodeAll(v).trim(),
  ].where((s) => s.isNotEmpty).toList();

  int? exthInt(int type) {
    final v = exth[type];
    if (v == null || v.isEmpty || v.first.length < 4) return null;
    final x = Bin(v.first).u32(0);
    return x == none32 ? null : x;
  }

  String decode(Uint8List b) => codec.decodeAll(b);
}

/// The MOBI locale's low byte is the Windows LANGID primary language
/// (MobileRead wiki "MOBI" § Locale). A subset.
const _mobiLang = {
  9: 'en',
  7: 'de',
  12: 'fr',
  10: 'es',
  16: 'it',
  19: 'nl',
  22: 'pt',
  25: 'ru',
  4: 'zh',
  17: 'ja',
  18: 'ko',
  21: 'pl',
  29: 'sv',
  6: 'da',
  20: 'nb',
  11: 'fi',
  14: 'hu',
  5: 'cs',
  31: 'tr',
  8: 'el',
  13: 'he',
  1: 'ar',
};

/// A MOBI/AZW/AZW3 book over a [PdbFile]: headers, metadata, text and
/// resources, each read from disk when asked for.
class MobiFile {
  final PdbFile pdb;
  final MobiHeader mobi; // record 0 (the MOBI7 header of a combo file)
  final MobiHeader? kf8; // the KF8 header (pure KF8: same as [mobi])
  final List<String> warnings = [];

  MobiFile._(this.pdb, this.mobi, this.kf8);

  static MobiFile open(PdbFile pdb) {
    if (pdb.type != 'BOOK' || pdb.creator != 'MOBI') {
      corrupt('not a MOBI PDB (${pdb.type}${pdb.creator})');
    }
    final h0 = MobiHeader.parse(pdb.record(0), 0);
    if (h0.encryption != 0) {
      throw ImportException(
        ImportErrorKind.drmProtected,
        'MOBI is DRM-protected (encryption type ${h0.encryption})',
        detected: 'mobi',
      );
    }
    MobiHeader? kf8;
    String? kf8Problem;
    if (h0.version >= 8) {
      kf8 = h0;
    } else {
      final boundary = h0.exthInt(121);
      if (boundary != null && boundary > 0 && boundary < pdb.count) {
        try {
          kf8 = MobiHeader.parse(pdb.record(boundary), boundary);
        } on ImportException catch (e) {
          kf8Problem =
              'KF8 half unreadable, using the MOBI7 half (${e.message})';
        }
      }
    }
    final book = MobiFile._(pdb, h0, kf8);
    if (kf8Problem != null) book.warnings.add(kf8Problem);
    book._checkText(h0);
    if (kf8 != null && !identical(kf8, h0)) book._checkText(kf8);
    return book;
  }

  void _checkText(MobiHeader h) {
    switch (h.compression) {
      case 1 || 2:
        break;
      case 17480:
        throw const ImportException(
          ImportErrorKind.unsupportedCompression,
          'MOBI uses HUFF/CDIC compression, which this version does not decode',
          detected: 'mobi-huffcdic',
        );
      default:
        corrupt('MOBI text uses unknown compression ${h.compression}');
    }
    if (h.textRecordCount == 0) corrupt('MOBI has no text records');
    if (h.recordBase + h.textRecordCount >= pdb.count) {
      truncated(
        'MOBI says it has ${h.textRecordCount} text records, but the file holds only ${pdb.count - 1 - h.recordBase}',
      );
    }
  }

  bool get isKf8 => kf8 != null;

  BookMetadata meta({required String fallbackTitle}) {
    final h = kf8 ?? mobi;
    final title =
        h.exthString(503) ??
        (h.fullName.isNotEmpty ? h.fullName : null) ??
        mobi.exthString(503) ??
        (pdb.displayName.isNotEmpty ? pdb.displayName : fallbackTitle);
    var authors = h.exthStrings(100);
    if (authors.isEmpty) authors = mobi.exthStrings(100);
    final lang =
        h.exthString(524) ?? mobi.exthString(524) ?? _mobiLang[h.locale & 0xFF];
    final cover = coverImage();
    final desc = h.exthString(103) ?? mobi.exthString(103);
    return BookMetadata(
      title: title,
      authors: authors,
      language: cleanLanguage(lang),
      publisher: h.exthString(101) ?? mobi.exthString(101),
      description: desc == null ? null : plainText(desc),
      cover: cover?.$2,
      coverMediaType: cover == null ? null : sniffImage(cover.$2)!.mime,
    );
  }

  /// (resource index, bytes) of the cover: EXTH 201, else the EXTH 202 thumbnail.
  (int, Uint8List)? coverImage() {
    for (final type in const [201, 202]) {
      final off = (kf8 ?? mobi).exthInt(type) ?? mobi.exthInt(type);
      if (off == null) continue;
      final img = resource(off);
      if (img != null && sniffImage(img) != null) return (off, img);
    }
    return null;
  }

  Uint8List _stripTrailing(Uint8List rec, int flags, int index) {
    var r = rec;
    for (var bit = 15; bit >= 1; bit--) {
      // Entries stack from the end; each set bit above bit 0 is one entry.
      if (flags & (1 << bit) != 0) {
        final size = varLenFromEnd(r);
        if (size > r.length) {
          corrupt(
            'text record $index: trailing entry of $size bytes is bigger than the record',
          );
        }
        r = Uint8List.sublistView(r, 0, r.length - size);
      }
    }
    if (flags & 1 != 0 && r.isNotEmpty) {
      final size = (r[r.length - 1] & 3) + 1;
      if (size > r.length) {
        corrupt(
          'text record $index: multibyte trailer is bigger than the record',
        );
      }
      r = Uint8List.sublistView(r, 0, r.length - size);
    }
    return r;
  }

  /// All decompressed text bytes for one header (MOBI7 or KF8).
  Uint8List rawText(MobiHeader h) {
    final out = BytesBuilder(copy: false);
    final cap = h.textLength * 2 + (1 << 20);
    for (var i = 1; i <= h.textRecordCount; i++) {
      final index = h.recordBase + i;
      final rec = _stripTrailing(pdb.record(index), h.trailingFlags, index);
      final text = h.compression == 2
          ? palmDocDecompress(rec, what: 'MOBI text record $index')
          : rec;
      if (text.length > 64 * 1024) {
        corrupt('MOBI text record $index decodes to ${text.length} bytes');
      }
      out.add(text);
      if (out.length > cap) {
        corrupt(
          'MOBI text decodes past twice its declared ${h.textLength} bytes',
        );
      }
    }
    return out.takeBytes();
  }

  /// Resource record [index] (0-based from the first resource record), as
  /// raw bytes. A MOBI7+KF8 combo file has one shared resource section that
  /// starts at the MOBI7 header's first-resource index; the KF8 header's own
  /// value does not point there (seen on unseal's alice-joint.mobi).
  Uint8List? resource(int index) {
    final first = mobi.firstResource;
    if (first == none32 || index < 0) return null;
    final r = first + index;
    if (r <= 0 || r >= pdb.count) return null;
    final n = pdb.recordLength(r);
    if (n == 0 || n > PdbFile.maxRecord) return null;
    return pdb.record(r);
  }
}
