import 'dart:typed_data';

import 'bin.dart';
import 'errors.dart';
import 'file_source.dart';

/// Palm Database container (the shell of MOBI, AZW, AZW3, PRC, PDB), read
/// record by record from disk. Layout per the MobileRead wiki "PDB": a
/// 78-byte header, then one 8-byte entry per record.
class PdbFile {
  final FileSource src;
  final String name; // raw 32-byte name, up to the first NUL
  final String type, creator;
  final List<int> offsets;

  static const maxRecord = 16 << 20;

  PdbFile._(this.src, this.name, this.type, this.creator, this.offsets);

  static PdbFile open(FileSource src) {
    if (src.length < 78) {
      truncated('PDB header needs 78 bytes, the file has ${src.length}');
    }
    final h = Bin(src.read(0, 78, what: 'PDB header'), 'PDB header');
    final n = h.u16(76);
    if (n == 0) corrupt('PDB has no records');
    final table = Bin(
      src.read(78, n * 8, what: 'PDB record table'),
      'PDB record table',
    );
    final offsets = List<int>.generate(n, (i) => table.u32(i * 8));
    if (offsets[0] < 78 + n * 8) {
      corrupt('PDB record 0 starts inside the header');
    }
    for (var i = 0; i < n; i++) {
      if (offsets[i] > src.length) {
        truncated(
          'PDB record $i starts past the end of the file (${offsets[i]} > ${src.length})',
        );
      }
      if (i > 0 && offsets[i] < offsets[i - 1]) {
        corrupt('PDB record $i starts before record ${i - 1}');
      }
    }
    var end = 0;
    while (end < 32 && h.b[end] != 0) {
      end++;
    }
    return PdbFile._(
      src,
      String.fromCharCodes(h.b, 0, end),
      h.asciiOr(60, 4),
      h.asciiOr(64, 4),
      offsets,
    );
  }

  int get count => offsets.length;

  int recordLength(int i) =>
      (i + 1 < count ? offsets[i + 1] : src.length) - offsets[i];

  Uint8List record(int i) {
    if (i < 0 || i >= count) corrupt('PDB has no record $i (it has $count)');
    final n = recordLength(i);
    if (n > maxRecord) tooLarge('PDB record $i is $n bytes');
    return src.read(offsets[i], n, what: 'PDB record $i');
  }

  /// The book's PDB name as a title: MOBI writes spaces as underscores.
  String get displayName => name.replaceAll('_', ' ').trim();
}
