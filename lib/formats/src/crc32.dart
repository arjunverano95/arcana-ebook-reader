import 'dart:typed_data';

final Uint32List _table = () {
  final t = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
    t[n] = c;
  }
  return t;
}();

/// CRC-32 (ISO 3309 / ZIP). Incremental: `crc32(b, crc32(a)) == crc32(a + b)`.
int crc32(List<int> data, [int crc = 0, int start = 0, int? end]) {
  var c = crc ^ 0xFFFFFFFF;
  final e = end ?? data.length;
  for (var i = start; i < e; i++) {
    c = _table[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}
