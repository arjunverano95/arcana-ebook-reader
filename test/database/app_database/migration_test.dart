// dart format width=80
import 'dart:convert';
import 'dart:io';

import 'package:arcana_ebook_reader/database/content_hash.dart';
import 'package:arcana_ebook_reader/database/database.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'generated/schema.dart';
import 'generated/schema_v1.dart' as v1;

/// Every row of every table, keyed by table, in a stable order.
Future<Map<String, List<Map<String, Object?>>>> _snapshot(
  GeneratedDatabase db,
) async {
  const orderBy = {
    'books': 'id',
    'reading_sessions': 'id',
    'bookmarks': 'id',
    'tags': 'id',
    'book_tags': 'book_id, tag_id',
  };
  return {
    for (final MapEntry(key: table, value: order) in orderBy.entries)
      table: [
        for (final row
            in await db
                .customSelect('SELECT * FROM $table ORDER BY $order')
                .get())
          row.data,
      ],
  };
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  group('simple database migrations', () {
    // These simple tests verify all possible schema updates with a simple (no
    // data) migration. This is a quick way to ensure that written database
    // migrations properly alter the schema.
    const versions = GeneratedHelper.versions;
    for (final (i, fromVersion) in versions.indexed) {
      group('from $fromVersion', () {
        for (final toVersion in versions.skip(i + 1)) {
          test('to $toVersion', () async {
            final schema = await verifier.schemaAt(fromVersion);
            final db = AppDatabase(schema.newConnection());
            await verifier.migrateAndValidate(db, toVersion);
            await db.close();
          });
        }
      });
    }
  });

  group('migration from v1 to v2 with data', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('arcana_migration_');
    });

    tearDown(() async {
      await dir.delete(recursive: true);
    });

    test('keeps every row, hashes files, and nulls later duplicates', () async {
      final twinBytes = utf8.encode('the same book, imported twice');
      final otherBytes = utf8.encode('a different book');
      final newerTwin = File(p.join(dir.path, 'newer.epub'))
        ..writeAsBytesSync(twinBytes);
      final olderTwin = File(p.join(dir.path, 'older.epub'))
        ..writeAsBytesSync(twinBytes);
      final other = File(p.join(dir.path, 'other.epub'))
        ..writeAsBytesSync(otherBytes);
      final missingPath = p.join(dir.path, 'missing.epub');
      final cover = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);

      v1.BooksCompanion book(
        String id, {
        required String title,
        required String path,
        required int addedDate,
        Uint8List? coverImageData,
      }) {
        return v1.BooksCompanion.insert(
          id: id,
          title: title,
          author: 'Author',
          addedDate: addedDate,
          isFavorite: 0,
          filePath: path,
          fileType: 'epub',
          fileSize: 1024,
          lastReadLocator: '',
          coverImageData: coverImageData ?? Uint8List(0),
          progressPercent: const Value(0.25),
        );
      }

      final schema = await verifier.schemaAt(1);
      final oldDb = v1.DatabaseAtV1(schema.newConnection());
      // The newer twin is inserted first and has the lower id, so only the
      // added date can make the older twin the one that keeps the hash.
      await oldDb
          .into(oldDb.books)
          .insert(
            book(
              'a-newer-twin',
              title: 'Dune (copy)',
              path: newerTwin.path,
              addedDate: 2000,
            ),
          );
      await oldDb
          .into(oldDb.books)
          .insert(
            book(
              'b-older-twin',
              title: 'Dune',
              path: olderTwin.path,
              addedDate: 1000,
              coverImageData: cover,
            ),
          );
      await oldDb
          .into(oldDb.books)
          .insert(
            book('c-other', title: 'Dune', path: other.path, addedDate: 3000),
          );
      await oldDb
          .into(oldDb.books)
          .insert(
            book(
              'd-missing',
              title: 'Gone',
              path: missingPath,
              addedDate: 4000,
            ),
          );
      await oldDb
          .into(oldDb.bookmarks)
          .insert(
            v1.BookmarksCompanion.insert(
              bookId: 'a-newer-twin',
              title: 'Chapter 1',
              locator: '',
              createdAt: 5000,
            ),
          );
      await oldDb
          .into(oldDb.readingSessions)
          .insert(
            v1.ReadingSessionsCompanion.insert(
              bookId: 'a-newer-twin',
              startTime: 6000,
              pagesRead: 3,
              durationMinutes: 12,
            ),
          );
      final tagId = await oldDb
          .into(oldDb.tags)
          .insert(v1.TagsCompanion.insert(name: 'scifi'));
      await oldDb
          .into(oldDb.bookTags)
          .insert(
            v1.BookTagsCompanion.insert(bookId: 'a-newer-twin', tagId: tagId),
          );
      final before = await _snapshot(oldDb);
      await oldDb.close();

      final db = AppDatabase(schema.newConnection());
      await verifier.migrateAndValidate(db, 2);
      final after = await _snapshot(db);

      // Every row of every table is still there, unchanged apart from the two
      // new columns.
      expect(after['books'], hasLength(4));
      expect([
        for (final row in after['books']!)
          Map.of(row)
            ..remove('content_hash')
            ..remove('converter_version'),
      ], before['books']);
      for (final table in ['reading_sessions', 'bookmarks', 'tags']) {
        expect(after[table], hasLength(1), reason: table);
        expect(after[table], before[table], reason: table);
      }
      expect(after['book_tags'], hasLength(1));
      expect(after['book_tags'], before['book_tags']);

      final books = {for (final b in await db.getAllBooks()) b.id: b};
      final twinHash = sha256.convert(twinBytes).toString();
      expect(twinHash, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(await contentHashOfFile(olderTwin.path), twinHash);

      expect(books['b-older-twin']!.contentHash, twinHash);
      expect(books['a-newer-twin']!.contentHash, isNull);
      expect(
        books['c-other']!.contentHash,
        await contentHashOfFile(other.path),
      );
      expect(books['c-other']!.contentHash, isNotNull);
      expect(books['d-missing']!.contentHash, isNull);
      expect(books.values.map((b) => b.converterVersion), everyElement(isNull));

      // Two different files with the same title both keep their rows.
      expect(
        books.values.where((b) => b.title == 'Dune').map((b) => b.id),
        unorderedEquals(['b-older-twin', 'c-other']),
      );
      expect(books['b-older-twin']!.coverImageData, cover);

      // Foreign keys are on once the migrated database is open.
      final pragma = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(pragma.read<int>('foreign_keys'), 1);

      await db.close();
      schema.close();
    });
  });
}
