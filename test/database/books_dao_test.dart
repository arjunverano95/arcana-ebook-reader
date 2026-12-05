import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

BooksCompanion _book(
  String id, {
  String? title,
  String? contentHash,
  int? converterVersion,
  double? progressPercent,
}) {
  return BooksCompanion.insert(
    id: id,
    title: title ?? 'Title $id',
    author: 'Author',
    addedDate: DateTime(2026, 12, 4),
    isFavorite: 0,
    filePath: '/books/$id.epub',
    fileType: 'epub',
    fileSize: 1024,
    lastReadLocator: '',
    contentHash: Value(contentHash),
    converterVersion: Value(converterVersion),
    progressPercent: Value(progressPercent),
  );
}

/// Records every statement that reaches the executor.
class _StatementLog extends QueryInterceptor {
  final List<String> kinds = [];
  final List<String> statements = [];

  void _log(String kind, String statement) {
    kinds.add(kind);
    statements.add(statement);
  }

  void clear() {
    kinds.clear();
    statements.clear();
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _log('select', statement);
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _log('update', statement);
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _log('insert', statement);
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _log('delete', statement);
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _log('custom', statement);
    return super.runCustom(executor, statement, args);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    _log('batched', statements.statements.join('; '));
    return super.runBatched(executor, statements);
  }
}

Matcher _failsWith(DbFailureReason reason) =>
    isA<DbFailure<Object?>>().having((f) => f.reason, 'reason', reason);

void main() {
  late AppDatabase db;
  late _StatementLog log;

  setUp(() {
    log = _StatementLog();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(log));
  });

  tearDown(() async {
    await db.close();
  });

  group('setFavorite', () {
    test('toggles on and off and changes nothing else in the row', () async {
      await db.insertBook(
        _book('b1', progressPercent: 0.4).copyWith(
          coverImageData: Value(Uint8List.fromList([1, 2, 3])),
          lastRead: Value(DateTime(2026, 12, 4, 9)),
          currentPage: const Value(12),
          totalPages: const Value(300),
          lastReadLocator: const Value('{"v":1,"kind":"epub","cfi":"x"}'),
        ),
      );
      final original = (await db.getBook('b1'))!;
      expect(original.isFavorite, 0);

      expect(await db.setFavorite('b1', true), isA<DbOk<void>>());
      expect(await db.getBook('b1'), original.copyWith(isFavorite: 1));

      expect(await db.setFavorite('b1', false), isA<DbOk<void>>());
      expect(await db.getBook('b1'), original);
    });

    test('an absent id is notFound', () async {
      expect(
        await db.setFavorite('nobody', true),
        _failsWith(DbFailureReason.notFound),
      );
    });
  });

  group('insertBook', () {
    test('the same contentHash twice is a duplicate', () async {
      expect(
        await db.insertBook(_book('first', contentHash: 'same')),
        isA<DbOk<void>>(),
      );

      expect(
        await db.insertBook(_book('second', contentHash: 'same')),
        _failsWith(DbFailureReason.duplicate),
      );
      expect((await db.getAllBooks()).map((b) => b.id), ['first']);
    });

    test('the same id twice is a duplicate', () async {
      await db.insertBook(_book('id', contentHash: 'h1'));

      expect(
        await db.insertBook(_book('id', contentHash: 'h2')),
        _failsWith(DbFailureReason.duplicate),
      );
    });

    test('two different files with the same title are both kept', () async {
      expect(
        await db.insertBook(_book('a', title: 'Dune', contentHash: 'h1')),
        isA<DbOk<void>>(),
      );
      expect(
        await db.insertBook(_book('b', title: 'Dune', contentHash: 'h2')),
        isA<DbOk<void>>(),
      );

      final books = await db.getAllBooks();
      expect(books.map((b) => b.id), unorderedEquals(['a', 'b']));
      expect(books.map((b) => b.title), everyElement('Dune'));
    });

    test('many rows may have no contentHash', () async {
      expect(await db.insertBook(_book('a')), isA<DbOk<void>>());
      expect(await db.insertBook(_book('b')), isA<DbOk<void>>());
      expect(await db.getTotalBooks(), 2);
    });
  });

  group('bookIdForContentHash', () {
    test('returns the id of the row with that hash', () async {
      await db.insertBook(_book('a', contentHash: 'h-a'));
      await db.insertBook(_book('b', contentHash: 'h-b'));

      expect(await db.bookIdForContentHash('h-b'), 'b');
    });

    test('returns null for a hash no row has', () async {
      await db.insertBook(_book('a', contentHash: 'h-a'));

      expect(await db.bookIdForContentHash('h-missing'), isNull);
    });

    test('a row with a null contentHash never matches', () async {
      await db.insertBook(_book('n'));

      expect(await db.bookIdForContentHash('h-unrelated'), isNull);
    });
  });

  group('deleteBook', () {
    test('removes the row and every child row and returns its paths', () async {
      await db.insertBook(
        _book('gone', contentHash: 'h-gone', converterVersion: 3),
      );
      await db.insertBook(_book('kept', contentHash: 'h-kept'));
      final tagId = await db.insertTag(TagsCompanion.insert(name: 'scifi'));
      await db.addTagToBook('gone', tagId);
      await db.addTagToBook('kept', tagId);
      const position = ReadingPosition.epub(cfi: 'epubcfi(/6/4)');
      for (final bookId in ['gone', 'gone', 'kept']) {
        expect(
          await db.addBookmark(
            bookId: bookId,
            position: position,
            title: 'mark',
          ),
          isA<DbOk<int>>(),
        );
      }
      await db.insertReadingSession(
        ReadingSessionsCompanion.insert(
          bookId: 'gone',
          startTime: DateTime(2026, 12, 4, 8),
          pagesRead: 4,
          durationMinutes: 20,
        ),
      );

      final result = await db.deleteBook('gone');

      expect(result, isA<DbOk<DeletedBook>>());
      final deleted = (result as DbOk<DeletedBook>).value;
      expect(deleted.filePath, '/books/gone.epub');
      expect(deleted.contentHash, 'h-gone');
      expect(deleted.converterVersion, 3);

      expect(await db.getBook('gone'), isNull);
      expect(await db.bookmarksFor('gone'), isEmpty);
      expect(await db.getReadingSessions('gone'), isEmpty);
      expect(await db.getBookTags('gone'), isEmpty);

      expect(await db.getBook('kept'), isNotNull);
      expect(await db.bookmarksFor('kept'), hasLength(1));
      expect((await db.getBooksByTag(tagId)).map((b) => b.id), ['kept']);
      expect((await db.getAllTags()).map((t) => t.name), ['scifi']);
    });

    test('an absent id is notFound', () async {
      expect(
        await db.deleteBook('nobody'),
        _failsWith(DbFailureReason.notFound),
      );
    });
  });

  group('foreign keys', () {
    test('are on', () async {
      final row = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(row.read<int>('foreign_keys'), 1);
    });

    test('an orphan bookmark is a constraint failure', () async {
      final result = await db.addBookmark(
        bookId: 'nobody',
        position: const ReadingPosition.page(page: 1, pageCount: 10),
        title: 'orphan',
      );

      expect(result, _failsWith(DbFailureReason.constraint));
      expect(await db.bookmarksFor('nobody'), isEmpty);
    });
  });

  test('deleteTag removes the tag and its links to books', () async {
    await db.insertBook(_book('a'));
    final tagId = await db.insertTag(TagsCompanion.insert(name: 'scifi'));
    await db.addTagToBook('a', tagId);

    expect(await db.deleteTag(tagId), 1);

    expect(await db.getAllTags(), isEmpty);
    expect(await db.getBookTags('a'), isEmpty);
    expect(await db.getBook('a'), isNotNull);
  });

  test('getTotalBooks counts with one COUNT query', () async {
    expect(await db.getTotalBooks(), 0);
    await db.insertBook(_book('a'));
    await db.insertBook(_book('b'));
    await db.insertBook(_book('c'));
    log.clear();

    expect(await db.getTotalBooks(), 3);

    expect(log.kinds, ['select']);
    expect(log.statements.single, contains('COUNT('));
  });

  test('the tag queries keep their join', () async {
    await db.insertBook(_book('a'));
    await db.insertBook(_book('b'));
    final scifi = await db.insertTag(TagsCompanion.insert(name: 'scifi'));
    final classic = await db.insertTag(TagsCompanion.insert(name: 'classic'));
    await db.addTagToBook('a', scifi);
    await db.addTagToBook('a', classic);
    await db.addTagToBook('b', scifi);

    expect(
      (await db.getBookTags('a')).map((t) => t.name),
      unorderedEquals(['scifi', 'classic']),
    );
    expect((await db.getBookTags('b')).map((t) => t.name), ['scifi']);
    expect(
      (await db.getBooksByTag(scifi)).map((b) => b.id),
      unorderedEquals(['a', 'b']),
    );
    expect((await db.getBooksByTag(classic)).map((b) => b.id), ['a']);
  });

  group('savePosition', () {
    final now = DateTime(2026, 12, 5, 10, 30);

    test('is one UPDATE and no SELECT', () async {
      await db.insertBook(_book('b1'));
      log.clear();

      final result = await db.savePosition(
        'b1',
        const ReadingPosition.epub(cfi: 'epubcfi(/6/4)', totalProgression: 0.5),
        now: now,
      );

      expect(result, isA<DbOk<void>>());
      expect(log.kinds, ['update']);
    });

    test('an epub position without a total leaves progress alone', () async {
      await db.insertBook(_book('b1', progressPercent: 0.25));
      const position = ReadingPosition.epub(href: 'ch2.xhtml', progression: 0);

      expect(
        await db.savePosition('b1', position, now: now),
        isA<DbOk<void>>(),
      );

      final book = (await db.getBook('b1'))!;
      expect(book.lastReadLocator, position.encode());
      expect(book.progressPercent, 0.25);
      expect(book.currentPage, isNull);
      expect(book.totalPages, isNull);
      expect(book.lastRead, now);
    });

    test('an epub position with a total writes it as a fraction', () async {
      await db.insertBook(_book('b1', progressPercent: 0.25));
      const position = ReadingPosition.epub(
        cfi: 'epubcfi(/6/8)',
        totalProgression: 0.6,
      );

      await db.savePosition('b1', position, now: now);

      final book = (await db.getBook('b1'))!;
      expect(book.lastReadLocator, position.encode());
      expect(book.progressPercent, 0.6);
    });

    test('a page position writes the page and the page count', () async {
      await db.insertBook(_book('b1'));
      const position = ReadingPosition.page(
        page: 42,
        pageCount: 310,
        totalProgression: 0.135,
      );

      expect(
        await db.savePosition('b1', position, now: now),
        isA<DbOk<void>>(),
      );

      final book = (await db.getBook('b1'))!;
      expect(book.lastReadLocator, position.encode());
      expect(book.currentPage, 42);
      expect(book.totalPages, 310);
      expect(book.progressPercent, 0.135);
      expect(book.lastRead, now);
    });

    test('an absent id is notFound', () async {
      expect(
        await db.savePosition(
          'nobody',
          const ReadingPosition.page(page: 1, pageCount: 2),
        ),
        _failsWith(DbFailureReason.notFound),
      );
    });
  });
}
