import 'dart:io';
import 'dart:typed_data';

import 'errors.dart';

/// Random access to the source file without loading it into memory. All
/// reads are synchronous: run [prepareImport] off the UI isolate
/// (`Isolate.run`) in the app.
class FileSource {
  final RandomAccessFile _raf;
  final int length;
  final String path;

  FileSource._(this._raf, this.length, this.path);

  static FileSource open(File f) {
    try {
      final raf = f.openSync();
      return FileSource._(raf, raf.lengthSync(), f.path);
    } on FileSystemException catch (e) {
      throw ImportException(
        ImportErrorKind.io,
        'cannot open ${f.path}: ${e.message}',
      );
    }
  }

  /// Exactly [n] bytes at [offset]. A range past the end of the file means
  /// the file was cut short, so this throws `truncated`.
  Uint8List read(int offset, int n, {String what = 'file'}) {
    if (offset < 0 || n < 0 || offset + n > length) {
      truncated(
        '$what needs bytes $offset..${offset + n}, but the file has only $length',
      );
    }
    final out = _readRaw(offset, n);
    if (out.length != n) truncated('$what: short read at $offset');
    return out;
  }

  /// Up to [n] bytes at [offset]: fewer at the end of the file, none past it.
  Uint8List readUpTo(int offset, int n) {
    if (offset >= length || n <= 0) return Uint8List(0);
    return _readRaw(offset, offset + n > length ? length - offset : n);
  }

  Uint8List _readRaw(int offset, int n) {
    try {
      _raf.setPositionSync(offset);
      return _raf.readSync(n);
    } on FileSystemException catch (e) {
      throw ImportException(
        ImportErrorKind.io,
        'cannot read $path: ${e.message}',
      );
    }
  }

  /// The file in [chunk]-sized pieces, in order.
  Iterable<Uint8List> chunks({int chunk = 1 << 18}) sync* {
    for (var off = 0; off < length; off += chunk) {
      yield readUpTo(off, chunk);
    }
  }

  void close() {
    try {
      _raf.closeSync();
    } on FileSystemException {
      // already closed
    }
  }
}
