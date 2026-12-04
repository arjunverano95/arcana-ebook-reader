import 'dart:io';

import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:drift/drift.dart';
import 'package:drift/isolate.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

BooksCompanion _book(String id, {String? contentHash}) {
  return BooksCompanion.insert(
    id: id,
    title: 'Title $id',
    author: 'Author',
    addedDate: DateTime(2026, 12, 4),
    isFavorite: 0,
    filePath: '/books/$id.epub',
    fileType: 'epub',
    fileSize: 1024,
    lastReadLocator: '',
    contentHash: Value(contentHash),
  );
}

SqliteException _sqlite(int extendedResultCode) =>
    SqliteException(extendedResultCode: extendedResultCode, message: 'test');

Matcher _failsWith(DbFailureReason reason) =>
    isA<DbFailure<Object?>>().having((f) => f.reason, 'reason', reason);

void main() {
  group('dbFailureReasonOf', () {
    test('UNIQUE and PRIMARY KEY violations are duplicates', () {
      expect(dbFailureReasonOf(_sqlite(2067)), DbFailureReason.duplicate);
      expect(dbFailureReasonOf(_sqlite(1555)), DbFailureReason.duplicate);
    });

    test('FOREIGN KEY and other constraint violations are constraint', () {
      expect(dbFailureReasonOf(_sqlite(787)), DbFailureReason.constraint);
      // NOT NULL, CHECK and the bare SQLITE_CONSTRAINT code.
      expect(dbFailureReasonOf(_sqlite(1299)), DbFailureReason.constraint);
      expect(dbFailureReasonOf(_sqlite(275)), DbFailureReason.constraint);
      expect(dbFailureReasonOf(_sqlite(19)), DbFailureReason.constraint);
    });

    test('FULL, IOERR, CANTOPEN and READONLY are unavailable', () {
      // 266 is SQLITE_IOERR_READ, an extended IOERR code.
      for (final code in [13, 10, 266, 14, 8]) {
        expect(
          dbFailureReasonOf(_sqlite(code)),
          DbFailureReason.unavailable,
          reason: 'code $code',
        );
      }
    });

    test('a closed database (StateError) is unavailable', () {
      expect(
        dbFailureReasonOf(StateError('closed')),
        DbFailureReason.unavailable,
      );
    });

    test('anything else is unknown', () {
      expect(dbFailureReasonOf(_sqlite(1)), DbFailureReason.unknown);
      expect(
        dbFailureReasonOf(const FormatException('x')),
        DbFailureReason.unknown,
      );
    });
  });

  group('guardDb', () {
    test('returns the value as DbOk', () async {
      final result = await guardDb(() async => 42);

      expect(result, isA<DbOk<int>>().having((r) => r.value, 'value', 42));
    });

    test('returns a thrown error as DbFailure with its reason', () async {
      final error = _sqlite(2067);

      final result = await guardDb<int>(() async => throw error);

      expect(result, _failsWith(DbFailureReason.duplicate));
      expect((result as DbFailure<int>).cause, same(error));
    });
  });

  test('a write on a closed database is unavailable', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.insertBook(_book('first'));
    await db.close();

    final result = await db.insertBook(_book('second'));

    expect(result, _failsWith(DbFailureReason.unavailable));
    expect((result as DbFailure<void>).cause, isA<StateError>());
  });

  group('a database opened in the background, as the app opens it', () {
    late Directory dir;
    late AppDatabase db;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('arcana_db_result_');
      db = AppDatabase(
        NativeDatabase.createInBackground(File(p.join(dir.path, 'app.db'))),
      );
    });

    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    test('a wrapped duplicate is still a duplicate', () async {
      expect(
        await db.insertBook(_book('first', contentHash: 'same')),
        isA<DbOk<void>>(),
      );

      final result = await db.insertBook(_book('second', contentHash: 'same'));

      expect(result, _failsWith(DbFailureReason.duplicate));
      expect(
        (result as DbFailure<void>).cause,
        isA<DriftRemoteException>().having(
          (e) => e.remoteCause,
          'remoteCause',
          isA<SqliteException>(),
        ),
      );
    });

    test('a wrapped foreign key failure is a constraint', () async {
      final result = await db.addBookmark(
        bookId: 'nobody',
        position: const ReadingPosition.page(page: 1, pageCount: 2),
        title: 'orphan',
      );

      expect(result, _failsWith(DbFailureReason.constraint));
    });
  });
}
