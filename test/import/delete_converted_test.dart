import 'dart:io';

import 'package:arcana_ebook_reader/database/database.dart' as db;
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late db.AppDatabase database;
  late Directory tmp;
  late Directory sourceDir;
  late Directory convertedDir;

  final hashA = 'a' * 64;
  final hashB = 'b' * 64;

  setUp(() async {
    database = db.AppDatabase.forTesting(NativeDatabase.memory());
    await DatabaseService.initialize(database);
    tmp = await Directory.systemTemp.createTemp('delete_converted_test');
    sourceDir = await Directory(p.join(tmp.path, 'books')).create();
    convertedDir = await Directory(p.join(tmp.path, 'converted')).create();
  });

  tearDown(() async {
    await database.close();
    await tmp.delete(recursive: true);
  });

  Future<File> sourceFile(String name) async {
    final file = File(p.join(sourceDir.path, name));
    await file.writeAsString('source $name');
    return file;
  }

  Book book(
    String id, {
    required String filePath,
    required String fileType,
    required String contentHash,
    int? converterVersion,
  }) => Book(
    id: id,
    title: 'Title $id',
    author: 'Author',
    addedDate: DateTime(2026, 12, 5),
    isFavorite: 0,
    filePath: filePath,
    fileType: fileType,
    fileSize: 12,
    lastReadLocator: '',
    coverImageData: const <int>[],
    contentHash: contentHash,
    converterVersion: converterVersion,
  );

  List<String> namesIn(Directory dir) =>
      dir.listSync().map((e) => p.basename(e.path)).toList()..sort();

  test(
    'deleting a converted book removes its source copy and converted EPUB',
    () async {
      final source = await sourceFile('a.kf8');
      final converted = File(
        convertedPathFor(hashA, converterVersion, booksDir: convertedDir.path),
      );
      await converted.writeAsString('converted');
      final added = await DatabaseService.addBook(
        book(
          'a',
          filePath: source.path,
          fileType: 'kf8',
          contentHash: hashA,
          converterVersion: converterVersion,
        ),
      );
      expect(added, isA<DbOk<void>>());

      final result = await DatabaseService.removeBook(
        'a',
        convertedDir: convertedDir,
      );

      expect(result, isA<DbOk<void>>());
      expect(await DatabaseService.getBook('a'), isA<DbFailure<Book>>());
      expect(await source.exists(), isFalse);
      expect(await converted.exists(), isFalse);
    },
  );

  test('only the deleted book\'s converted file goes', () async {
    final source = await sourceFile('a.kf8');
    final mine = File(
      convertedPathFor(hashA, converterVersion, booksDir: convertedDir.path),
    );
    final other = File(
      convertedPathFor(hashB, converterVersion, booksDir: convertedDir.path),
    );
    await mine.writeAsString('mine');
    await other.writeAsString('other');
    await DatabaseService.addBook(
      book(
        'a',
        filePath: source.path,
        fileType: 'kf8',
        contentHash: hashA,
        converterVersion: converterVersion,
      ),
    );

    await DatabaseService.removeBook('a', convertedDir: convertedDir);

    expect(await mine.exists(), isFalse);
    expect(await other.exists(), isTrue);
  });

  for (final type in ['epub', 'pdf', 'cbz']) {
    test('deleting a $type book leaves the converted folder alone', () async {
      final source = await sourceFile('a.$type');
      // A file whose name a converted lookup could hit if the guard failed.
      final unrelated = File(
        convertedPathFor(hashA, converterVersion, booksDir: convertedDir.path),
      );
      await unrelated.writeAsString('unrelated');
      await File(p.join(convertedDir.path, 'notes.txt')).writeAsString('x');
      final before = namesIn(convertedDir);
      await DatabaseService.addBook(
        book('a', filePath: source.path, fileType: type, contentHash: hashA),
      );

      final result = await DatabaseService.removeBook(
        'a',
        convertedDir: convertedDir,
      );

      expect(result, isA<DbOk<void>>());
      expect(await source.exists(), isFalse);
      expect(before, hasLength(2));
      expect(namesIn(convertedDir), before);
    });
  }

  test('a missing converted file is not an error', () async {
    final source = await sourceFile('a.kf8');
    await DatabaseService.addBook(
      book(
        'a',
        filePath: source.path,
        fileType: 'kf8',
        contentHash: hashA,
        converterVersion: converterVersion,
      ),
    );
    expect(namesIn(convertedDir), isEmpty);

    final result = await DatabaseService.removeBook(
      'a',
      convertedDir: convertedDir,
    );

    expect(result, isA<DbOk<void>>());
    expect(await DatabaseService.getBook('a'), isA<DbFailure<Book>>());
    expect(namesIn(convertedDir), isEmpty);
  });

  group('findBookIdByContentHash', () {
    test(
      'gives the id for a stored hash and null for an unknown one',
      () async {
        final source = await sourceFile('a.epub');
        await DatabaseService.addBook(
          book(
            'a',
            filePath: source.path,
            fileType: 'epub',
            contentHash: hashA,
          ),
        );

        final found = await DatabaseService.findBookIdByContentHash(hashA);
        final unknown = await DatabaseService.findBookIdByContentHash(hashB);

        expect(found, isA<DbOk<String?>>());
        expect((found as DbOk<String?>).value, 'a');
        expect(unknown, isA<DbOk<String?>>());
        expect((unknown as DbOk<String?>).value, isNull);
      },
    );
  });
}
