import 'dart:typed_data';

import 'errors.dart';

/// Bounds-checked reads over a byte buffer. A read past the end throws a
/// typed [ImportException] (corrupt) instead of a RangeError, so a malformed
/// book fails as E2 and never as a crash.
class Bin {
  final Uint8List b;

  /// Names the buffer in error messages: `record 0`, `INDX`, `ZIP end record`.
  final String what;

  const Bin(this.b, [this.what = 'data']);

  int get length => b.length;

  void need(int o, int n) {
    if (o < 0 || n < 0 || o + n > b.length) {
      corrupt(
        '$what: read of $n bytes at offset $o runs past its end (${b.length} bytes)',
      );
    }
  }

  int u8(int o) {
    need(o, 1);
    return b[o];
  }

  int u16(int o) {
    need(o, 2);
    return (b[o] << 8) | b[o + 1];
  }

  int u32(int o) {
    need(o, 4);
    return (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  }

  int le16(int o) {
    need(o, 2);
    return b[o] | (b[o + 1] << 8);
  }

  int le32(int o) {
    need(o, 4);
    return b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
  }

  /// A u32 when the header is long enough, else [fallback] (MOBI uses
  /// 0xFFFFFFFF for "absent"; short old headers simply lack the field).
  int u32Or(int o, [int fallback = 0xFFFFFFFF]) =>
      o >= 0 && o + 4 <= b.length ? u32(o) : fallback;

  Uint8List view(int o, int n) {
    need(o, n);
    return Uint8List.sublistView(b, o, o + n);
  }

  String ascii(int o, int n) {
    need(o, n);
    return String.fromCharCodes(b, o, o + n);
  }

  /// [ascii] that returns '' instead of throwing when out of range.
  String asciiOr(int o, int n) => o >= 0 && n >= 0 && o + n <= b.length
      ? String.fromCharCodes(b, o, o + n)
      : '';
}

bool hasPrefix(List<int> b, List<int> sig, [int at = 0]) {
  if (at < 0 || b.length < at + sig.length) return false;
  for (var i = 0; i < sig.length; i++) {
    if (b[at + i] != sig[i]) return false;
  }
  return true;
}

int indexOfBytes(List<int> b, List<int> sig, {int from = 0, int? limit}) {
  final end =
      (limit == null || limit > b.length ? b.length : limit) - sig.length;
  for (var i = from < 0 ? 0 : from; i <= end; i++) {
    if (b[i] == sig[0] && hasPrefix(b, sig, i)) return i;
  }
  return -1;
}

int lastIndexOfBytes(List<int> b, List<int> sig) {
  for (var i = b.length - sig.length; i >= 0; i--) {
    if (b[i] == sig[0] && hasPrefix(b, sig, i)) return i;
  }
  return -1;
}

/// Forward variable-width integer (MOBI INDX/CNCX): 7 bits per byte, and the
/// byte with the high bit set ends the number. `length` 0 means no bytes left.
({int value, int length}) varLenForward(Uint8List b, int pos) {
  var value = 0, length = 0;
  for (var i = pos; i < pos + 5 && i < b.length; i++) {
    final byte = b[i];
    value = (value << 7) | (byte & 0x7f);
    length++;
    if (byte & 0x80 != 0) break;
  }
  return (value: value, length: length);
}

/// Backward variable-width integer (MOBI trailing entries): read the last
/// four bytes forward; a byte with the high bit set restarts the number.
int varLenFromEnd(Uint8List b) {
  var value = 0;
  final start = b.length - 4 < 0 ? 0 : b.length - 4;
  for (var i = start; i < b.length; i++) {
    final byte = b[i];
    if (byte & 0x80 != 0) value = 0;
    value = (value << 7) | (byte & 0x7f);
  }
  return value;
}

/// Little-endian writers for the ZIP writer.
void putLe16(BytesBuilder out, int v) => out
  ..addByte(v & 0xFF)
  ..addByte((v >> 8) & 0xFF);

void putLe32(BytesBuilder out, int v) => out
  ..addByte(v & 0xFF)
  ..addByte((v >> 8) & 0xFF)
  ..addByte((v >> 16) & 0xFF)
  ..addByte((v >> 24) & 0xFF);
