import 'package:crypto/crypto.dart';

import 'file_source.dart';

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// SHA-256 of the source bytes, hex, streamed in 1 MB chunks. This is the
/// L7 duplicate key: the same file imported twice gives the same hash,
/// whatever its name or extension.
String sha256Hex(FileSource src) {
  final out = _DigestSink();
  final input = sha256.startChunkedConversion(out);
  for (final c in src.chunks(chunk: 1 << 20)) {
    input.add(c);
  }
  input.close();
  return out.value.toString();
}
