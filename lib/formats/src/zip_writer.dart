import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'bin.dart';
import 'crc32.dart';
import 'errors.dart';

/// Writes a ZIP straight to disk, one entry at a time. Output is
/// deterministic: every entry is dated 1980-01-01 00:00 (the DOS epoch) and
/// entries keep the order they were added in.
class ZipWriter {
  final RandomAccessFile _f;
  final _central = BytesBuilder();
  final _names = <String>{};
  int _offset = 0, _count = 0;

  static const _dosTime = 0, _dosDate = (0 << 9) | (1 << 5) | 1;

  ZipWriter(this._f);

  /// Adds one entry. [compress] deflates it unless that makes it bigger.
  /// Images go in stored (they are already compressed); text is deflated.
  void add(String name, List<int> data, {bool compress = true}) {
    if (!_names.add(name)) throw StateError('duplicate ZIP entry $name');
    final crc = crc32(data);
    List<int> body = data;
    var method = 0;
    if (compress && data.length > 128) {
      final z = ZLibEncoder(raw: true, level: 6).convert(data);
      if (z.length < data.length) {
        body = z;
        method = 8;
      }
    }
    final nameBytes = utf8.encode(name);
    final flags = nameBytes.any((c) => c > 0x7F) ? 0x800 : 0;
    final h = BytesBuilder();
    putLe32(h, 0x04034b50);
    putLe16(h, 20);
    putLe16(h, flags);
    putLe16(h, method);
    putLe16(h, _dosTime);
    putLe16(h, _dosDate);
    putLe32(h, crc);
    putLe32(h, body.length);
    putLe32(h, data.length);
    putLe16(h, nameBytes.length);
    putLe16(h, 0);
    h.add(nameBytes);
    final header = h.takeBytes();
    _f.writeFromSync(header);
    _f.writeFromSync(body);

    putLe32(_central, 0x02014b50);
    putLe16(_central, 20);
    putLe16(_central, 20);
    putLe16(_central, flags);
    putLe16(_central, method);
    putLe16(_central, _dosTime);
    putLe16(_central, _dosDate);
    putLe32(_central, crc);
    putLe32(_central, body.length);
    putLe32(_central, data.length);
    putLe16(_central, nameBytes.length);
    putLe16(_central, 0); // extra
    putLe16(_central, 0); // comment
    putLe16(_central, 0); // disk
    putLe16(_central, 0); // internal attributes
    putLe32(_central, 0); // external attributes
    putLe32(_central, _offset);
    _central.add(nameBytes);

    _offset += header.length + body.length;
    _count++;
    if (_offset > 0xFFFFFFFF - 0x10000 || _count > 0xFFFE) {
      tooLarge('output EPUB would need ZIP64');
    }
  }

  /// Writes the central directory and the end record.
  void finish() {
    final cd = _central.takeBytes();
    _f.writeFromSync(cd);
    final end = BytesBuilder();
    putLe32(end, 0x06054b50);
    putLe16(end, 0);
    putLe16(end, 0);
    putLe16(end, _count);
    putLe16(end, _count);
    putLe32(end, cd.length);
    putLe32(end, _offset);
    putLe16(end, 0);
    _f.writeFromSync(end.takeBytes());
  }
}

Uint8List utf8Bytes(String s) => utf8.encode(s);
