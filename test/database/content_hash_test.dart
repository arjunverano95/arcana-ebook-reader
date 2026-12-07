import 'dart:io';

import 'package:arcana_ebook_reader/database/content_hash.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('arcana_content_hash_');
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('is the lowercase hex SHA-256 of the whole file', () async {
    // Larger than one read chunk, so the streamed digest covers every chunk.
    final bytes = List<int>.generate(200 * 1024, (i) => i % 251);
    final file = File(p.join(dir.path, 'book.epub'))..writeAsBytesSync(bytes);

    final hash = await contentHashOfFile(file.path);

    expect(hash, sha256.convert(bytes).toString());
    expect(hash, matches(RegExp(r'^[0-9a-f]{64}$')));
  });

  test('the same bytes under another name give the same hash', () async {
    final a = File(p.join(dir.path, 'a.epub'))..writeAsStringSync('same');
    final b = File(p.join(dir.path, 'b.EPUB'))..writeAsStringSync('same');

    expect(await contentHashOfFile(a.path), await contentHashOfFile(b.path));
  });

  test('is null for a missing file or a directory, and never throws', () async {
    expect(await contentHashOfFile(p.join(dir.path, 'missing.epub')), isNull);
    expect(await contentHashOfFile(dir.path), isNull);
  });
}
