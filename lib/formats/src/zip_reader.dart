import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'bin.dart';
import 'crc32.dart';
import 'errors.dart';
import 'file_source.dart';

class ZipEntry {
  final String name;
  final int method, flags, crc, compressedSize, size, localHeaderOffset;

  const ZipEntry(
    this.name,
    this.method,
    this.flags,
    this.crc,
    this.compressedSize,
    this.size,
    this.localHeaderOffset,
  );

  bool get isDirectory => name.endsWith('/');
  bool get encrypted => flags & 1 != 0;
}

class _Collect implements Sink<List<int>> {
  final parts = <List<int>>[];
  @override
  void add(List<int> data) => parts.add(data);
  @override
  void close() {}
}

/// Reads a ZIP from its central directory, without loading the archive.
/// Each entry read is size-capped, length-checked and CRC-checked, so a ZIP
/// bomb, a cut-off file or a damaged entry gives a typed error.
class ZipReader {
  final FileSource src;
  final List<ZipEntry> entries;
  final Map<String, ZipEntry> _byName;

  static const maxEntries = 200000;

  ZipReader._(this.src, this.entries)
    : _byName = {for (final e in entries.reversed) e.name: e};

  static ZipReader open(FileSource src) {
    if (src.length < 22) {
      truncated(
        'ZIP is ${src.length} bytes, too short for an end record',
        detected: 'zip',
      );
    }
    final tailLen = src.length < 22 + 0xFFFF ? src.length : 22 + 0xFFFF;
    final tail = src.read(
      src.length - tailLen,
      tailLen,
      what: 'ZIP end record',
    );
    var at = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (tail[i] == 0x50 &&
          tail[i + 1] == 0x4B &&
          tail[i + 2] == 5 &&
          tail[i + 3] == 6) {
        at = i;
        break;
      }
    }
    if (at < 0) {
      truncated(
        'ZIP has no end-of-central-directory record (the file was cut short?)',
        detected: 'zip',
      );
    }
    final t = Bin(tail, 'ZIP end record');
    final count = t.le16(at + 10),
        cdSize = t.le32(at + 12),
        cdOffset = t.le32(at + 16);
    if (count == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) {
      throw const ImportException(
        ImportErrorKind.unsupportedFormat,
        'ZIP64 archives are not supported',
        detected: 'zip64',
      );
    }
    if (count > maxEntries) {
      tooLarge('ZIP has $count entries (limit $maxEntries)');
    }
    if (cdOffset + cdSize > src.length) {
      truncated(
        'ZIP central directory runs past the end of the file',
        detected: 'zip',
      );
    }
    final cd = Bin(
      src.read(cdOffset, cdSize, what: 'ZIP central directory'),
      'ZIP central directory',
    );
    final entries = <ZipEntry>[];
    var p = 0;
    for (var i = 0; i < count; i++) {
      if (cd.le32(p) != 0x02014b50) {
        corrupt(
          'ZIP central directory entry $i has a bad signature',
          detected: 'zip',
        );
      }
      final flags = cd.le16(p + 8),
          method = cd.le16(p + 10),
          crc = cd.le32(p + 16);
      final csize = cd.le32(p + 20), usize = cd.le32(p + 24);
      final nameLen = cd.le16(p + 28),
          extraLen = cd.le16(p + 30),
          commentLen = cd.le16(p + 32);
      final local = cd.le32(p + 42);
      final raw = cd.view(p + 46, nameLen);
      final name =
          (flags & 0x800 != 0
                  ? utf8.decode(raw, allowMalformed: true)
                  : _cp437OrUtf8(raw))
              .replaceAll(r'\', '/');
      if (csize == 0xFFFFFFFF || usize == 0xFFFFFFFF || local == 0xFFFFFFFF) {
        throw const ImportException(
          ImportErrorKind.unsupportedFormat,
          'ZIP64 entries are not supported',
          detected: 'zip64',
        );
      }
      entries.add(ZipEntry(name, method, flags, crc, csize, usize, local));
      p += 46 + nameLen + extraLen + commentLen;
    }
    return ZipReader._(src, entries);
  }

  /// Names are ASCII in practice; a non-UTF-8 high byte means CP437 (the ZIP
  /// default), which only matters for display, so Latin-1 is close enough.
  static String _cp437OrUtf8(Uint8List raw) {
    try {
      return utf8.decode(raw);
    } on FormatException {
      return latin1.decode(raw);
    }
  }

  ZipEntry? find(String name) => _byName[name];

  /// Case-insensitive lookup, for paths that differ only in case.
  ZipEntry? findIgnoreCase(String name) {
    final e = _byName[name];
    if (e != null) return e;
    final l = name.toLowerCase();
    for (final x in entries) {
      if (x.name.toLowerCase() == l) return x;
    }
    return null;
  }

  int _dataStart(ZipEntry e) {
    final h = Bin(
      src.read(e.localHeaderOffset, 30, what: 'ZIP local header of ${e.name}'),
      'ZIP local header',
    );
    if (h.le32(0) != 0x04034b50) {
      corrupt('ZIP local header of ${e.name} has a bad signature');
    }
    return e.localHeaderOffset + 30 + h.le16(26) + h.le16(28);
  }

  void _check(ZipEntry e, int maxBytes) {
    if (e.encrypted) {
      throw ImportException(
        ImportErrorKind.drmProtected,
        'ZIP entry ${e.name} is encrypted',
      );
    }
    if (e.method != 0 && e.method != 8) {
      throw ImportException(
        ImportErrorKind.unsupportedCompression,
        'ZIP entry ${e.name} uses compression method ${e.method}',
      );
    }
    if (e.size > maxBytes) {
      tooLarge('ZIP entry ${e.name} is ${e.size} bytes (limit $maxBytes)');
    }
  }

  /// The entry's bytes in order, inflated, capped at [maxBytes], then checked
  /// against the directory's size and CRC once the last chunk is out.
  Iterable<Uint8List> chunks(
    ZipEntry e, {
    required int maxBytes,
    int chunk = 1 << 18,
  }) sync* {
    _check(e, maxBytes);
    final start = _dataStart(e);
    if (start + e.compressedSize > src.length) {
      truncated('ZIP entry ${e.name} runs past the end of the file');
    }
    var crc = 0, total = 0;
    Uint8List take(List<int> c) {
      total += c.length;
      if (total > maxBytes) {
        tooLarge('ZIP entry ${e.name} inflates past $maxBytes bytes');
      }
      if (total > e.size) {
        corrupt(
          'ZIP entry ${e.name} inflates past its declared ${e.size} bytes',
        );
      }
      crc = crc32(c, crc);
      return c is Uint8List ? c : Uint8List.fromList(c);
    }

    if (e.method == 0) {
      for (var off = 0; off < e.compressedSize; off += chunk) {
        final n = e.compressedSize - off < chunk
            ? e.compressedSize - off
            : chunk;
        yield take(src.read(start + off, n, what: 'ZIP entry ${e.name}'));
      }
    } else {
      final out = _Collect();
      final inflater = ZLibDecoder(raw: true).startChunkedConversion(out);
      for (var off = 0; off <= e.compressedSize; off += chunk) {
        final n = e.compressedSize - off < chunk
            ? e.compressedSize - off
            : chunk;
        try {
          if (n > 0) {
            inflater.add(src.read(start + off, n, what: 'ZIP entry ${e.name}'));
          }
          if (off + chunk > e.compressedSize) inflater.close();
        } on FormatException catch (x) {
          corrupt('ZIP entry ${e.name} has bad deflate data (${x.message})');
        } on FileSystemException catch (x) {
          corrupt('ZIP entry ${e.name} has bad deflate data (${x.message})');
        }
        final parts = List.of(out.parts);
        out.parts.clear();
        for (final p in parts) {
          yield take(p);
        }
      }
    }
    if (total != e.size) {
      corrupt(
        'ZIP entry ${e.name} holds $total bytes; the directory says ${e.size}',
      );
    }
    if (crc != e.crc) corrupt('ZIP entry ${e.name} fails its CRC check');
  }

  Uint8List read(ZipEntry e, {required int maxBytes}) {
    final b = BytesBuilder(copy: false);
    for (final c in chunks(e, maxBytes: maxBytes)) {
      b.add(c);
    }
    return b.takeBytes();
  }

  /// The first [n] inflated bytes (or fewer), for sniffing. No CRC check.
  Uint8List prefix(ZipEntry e, int n) {
    if (e.encrypted || (e.method != 0 && e.method != 8)) return Uint8List(0);
    final b = BytesBuilder(copy: false);
    final it = chunks(e, maxBytes: 1 << 62, chunk: 16384).iterator;
    try {
      while (b.length < n && it.moveNext()) {
        b.add(it.current);
      }
    } on ImportException {
      // a damaged entry sniffs as nothing; reading it for real reports why
    }
    final all = b.takeBytes();
    return all.length > n ? Uint8List.sublistView(all, 0, n) : all;
  }
}
