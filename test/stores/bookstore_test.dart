import 'dart:io';

import 'package:arcana_ebook_reader/database/content_hash.dart';
import 'package:arcana_ebook_reader/database/database.dart' as db;
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';
import 'package:path/path.dart' as p;

/// Records the kind and SQL of every select and update that reaches the
/// executor.
class _StatementCounter extends QueryInterceptor {
  final List<String> selects = [];
  final List<String> updates = [];

  void clear() {
    selects.clear();
    updates.clear();
  }

  /// Selects on `books` that carry no WHERE: a full reload.
  List<String> get fullBookSelects => selects
      .where((s) => s.contains('FROM "books"') && !s.contains('WHERE'))
      .toList();

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add(statement);
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    updates.add(statement);
    return super.runUpdate(executor, statement, args);
  }
}

Matcher _failsWith(DbFailureReason reason) =>
    isA<DbFailure<Object?>>().having((f) => f.reason, 'reason', reason);

void main() {
  late db.AppDatabase database;
  late _StatementCounter counter;
  late Bookstore store;
  late Directory dir;

  /// A book whose file holds [content], written under the temp directory.
  Book book(
    String id, {
    String? content,
    String? title,
    int isFavorite = 0,
    DateTime? lastRead,
    String? contentHash,
    String? file,
  }) {
    final path = p.join(dir.path, file ?? '$id.epub');
    File(path).writeAsStringSync(content ?? 'content of $id');
    return Book(
      id: id,
      title: title ?? 'Title $id',
      author: 'Author',
      lastRead: lastRead,
      addedDate: DateTime(2026, 12, 4),
      isFavorite: isFavorite,
      filePath: path,
      fileType: 'epub',
      fileSize: 10,
      lastReadLocator: '',
      coverImageData: const <int>[],
      contentHash: contentHash,
    );
  }

  /// Seeds through the service, so the books are hashed like a real import.
  Future<void> seed(Book b) async {
    expect(await DatabaseService.addBook(b), isA<DbOk<void>>());
  }

  setUp(() async {
    counter = _StatementCounter();
    database = db.AppDatabase.forTesting(
      NativeDatabase.memory().interceptWith(counter),
    );
    await DatabaseService.initialize(database);
    store = Bookstore();
    dir = Directory.systemTemp.createTempSync('bookstore_test');
  });

  tearDown(() async {
    await database.close();
    dir.deleteSync(recursive: true);
  });

  group('savePosition', () {
    test(
      'is one UPDATE and refreshes the book without a full reload',
      () async {
        await seed(book('a'));
        await seed(book('b'));
        await store.getBooks();
        expect(store.recentlyReadBooks, isEmpty);

        var fired = 0;
        final dispose = reaction((_) => store.books, (_) => fired++);
        counter.clear();

        const position = ReadingPosition.epub(
          cfi: 'epubcfi(/6/4)',
          totalProgression: 0.25,
        );
        final result = await store.savePosition('b', position);

        dispose();
        expect(result, isA<DbOk<void>>());
        expect(counter.updates, hasLength(1));
        expect(counter.fullBookSelects, isEmpty);
        expect(fired, 1);

        final saved = store.books.firstWhere((b) => b.id == 'b');
        expect(saved.lastReadLocator, position.encode());
        expect(saved.progressPercent, 0.25);
        expect(store.books.map((b) => b.id), ['a', 'b']);
        expect(store.recentlyReadBooks.map((b) => b.id), ['b']);
      },
    );

    test('moves the book to the front of the recently read list', () async {
      await seed(book('a', lastRead: DateTime(2026, 12, 1)));
      await seed(book('b', lastRead: DateTime(2026, 12, 2)));
      await Future.wait([
        store.getBooks(),
        store.getFavoriteBooks(),
        store.getRecentlyReadBooks(),
      ]);
      expect(store.recentlyReadBooks.map((b) => b.id), ['b', 'a']);

      await store.savePosition(
        'a',
        const ReadingPosition.epub(cfi: 'epubcfi(/6/2)'),
      );

      expect(store.recentlyReadBooks.map((b) => b.id), ['a', 'b']);
    });

    test('reports notFound for an unknown book and changes nothing', () async {
      await seed(book('a'));
      await store.getBooks();
      final before = store.books;

      final result = await store.savePosition(
        'missing',
        const ReadingPosition.epub(cfi: 'epubcfi(/6/2)'),
      );

      expect(result, _failsWith(DbFailureReason.notFound));
      expect(store.books, same(before));
    });
  });

  group('favorites', () {
    test(
      'setFavorite adds and removes the book without a full reload',
      () async {
        await seed(book('a'));
        await Future.wait([
          store.getBooks(),
          store.getFavoriteBooks(),
          store.getRecentlyReadBooks(),
        ]);
        final original = store.books.single;
        counter.clear();

        expect(await store.setFavorite('a', true), isA<DbOk<void>>());
        expect(store.favoriteBooks.map((b) => b.id), ['a']);
        expect(store.books.single, original.copyWith(isFavorite: 1));

        expect(await store.setFavorite('a', false), isA<DbOk<void>>());
        expect(store.favoriteBooks, isEmpty);
        expect(store.books.single, original);

        expect(counter.fullBookSelects, isEmpty);
      },
    );

    test('toggleFavorite flips the flag each time', () async {
      await seed(book('a'));
      await Future.wait([
        store.getBooks(),
        store.getFavoriteBooks(),
        store.getRecentlyReadBooks(),
      ]);
      final original = store.books.single;
      counter.clear();

      await store.toggleFavorite('a');
      expect(store.favoriteBooks.map((b) => b.id), ['a']);
      expect(store.books.single, original.copyWith(isFavorite: 1));

      await store.toggleFavorite('a');
      expect(store.favoriteBooks, isEmpty);
      expect(store.books.single, original);

      expect(counter.fullBookSelects, isEmpty);
    });

    test(
      'the service updateFavorite toggles and reports a missing book',
      () async {
        await seed(book('a'));

        await DatabaseService.updateFavorite('a');
        expect(
          (await DatabaseService.getBook('a') as DbOk<Book>).value.isFavorite,
          1,
        );

        await DatabaseService.updateFavorite('a');
        expect(
          (await DatabaseService.getBook('a') as DbOk<Book>).value.isFavorite,
          0,
        );

        expect(
          await DatabaseService.updateFavorite('missing'),
          _failsWith(DbFailureReason.notFound),
        );
      },
    );
  });

  group('failures reach the caller', () {
    test('addBook on a closed database is unavailable', () async {
      final b = book('a');
      // Open the database first: closing one that never opened reopens on use.
      await database.getAllBooks();
      await database.close();

      expect(await store.addBook(b), _failsWith(DbFailureReason.unavailable));
      expect(store.books, isEmpty);
    });

    test(
      'getBooks on a closed database sets loadError and keeps the list',
      () async {
        await seed(book('a'));
        await store.getBooks();
        expect(store.loadError, isNull);
        final before = store.books;

        await database.close();
        await store.getBooks();

        expect(store.loadError, DbFailureReason.unavailable);
        expect(store.books, same(before));
        expect(store.isLoading, isFalse);
      },
    );

    test('a later successful load clears loadError', () async {
      await seed(book('a'));
      await database.close();
      await store.getBooks();
      expect(store.loadError, DbFailureReason.unavailable);

      database = db.AppDatabase.forTesting(NativeDatabase.memory());
      await DatabaseService.initialize(database);
      await store.getBooks();

      expect(store.loadError, isNull);
    });

    test('the same file twice is a duplicate; a shared title is not', () async {
      final first = book('a', file: 'shared.epub');
      expect(await store.addBook(first), isA<DbOk<void>>());

      final again = Book(
        id: 'b',
        title: 'Other title',
        author: first.author,
        addedDate: first.addedDate,
        isFavorite: 0,
        filePath: first.filePath,
        fileType: 'epub',
        fileSize: 10,
        lastReadLocator: '',
        coverImageData: const <int>[],
      );
      expect(await store.addBook(again), _failsWith(DbFailureReason.duplicate));
      expect(store.books.map((b) => b.id), ['a']);

      final sameTitle = book('c', title: 'Title a', content: 'different file');
      expect(await store.addBook(sameTitle), isA<DbOk<void>>());
      expect(store.books.map((b) => b.id), ['a', 'c']);
      expect(store.books.map((b) => b.title), ['Title a', 'Title a']);
    });
  });

  group('addBook', () {
    test('hashes the file when the book has no contentHash', () async {
      final b = book('a', content: 'hash me');
      expect(b.contentHash, isNull);

      expect(await store.addBook(b), isA<DbOk<void>>());

      final expected = await contentHashOfFile(b.filePath);
      expect(expected, isNotNull);
      expect(store.books.single.contentHash, expected);
      expect((await database.getBook('a'))!.contentHash, expected);
    });

    test('keeps a contentHash the book already has', () async {
      final b = book('a', contentHash: 'given');

      await store.addBook(b);

      expect(store.books.single.contentHash, 'given');
    });

    test('stores an empty cover as NULL and reads it back as empty', () async {
      await store.addBook(book('a'));

      expect((await database.getBook('a'))!.coverImageData, isNull);
      expect(store.books.single.coverImageData, isEmpty);
    });

    test('refreshes one book without a full reload', () async {
      await store.getBooks();
      counter.clear();

      await store.addBook(
        book('a', isFavorite: 1, lastRead: DateTime(2026, 12, 3)),
      );

      expect(counter.fullBookSelects, isEmpty);
      expect(store.books.map((b) => b.id), ['a']);
      expect(store.favoriteBooks.map((b) => b.id), ['a']);
      expect(store.recentlyReadBooks.map((b) => b.id), ['a']);
    });
  });

  group('deleteBook', () {
    test('removes the book from every list and deletes its file', () async {
      final doomed = book('a', isFavorite: 1, lastRead: DateTime(2026, 12, 3));
      await seed(doomed);
      await seed(book('b'));
      await Future.wait([
        store.getBooks(),
        store.getFavoriteBooks(),
        store.getRecentlyReadBooks(),
      ]);
      expect(store.books, hasLength(2));
      expect(store.favoriteBooks, hasLength(1));
      expect(store.recentlyReadBooks, hasLength(1));
      counter.clear();

      final result = await store.deleteBook('a');

      expect(result, isA<DbOk<void>>());
      expect(store.books.map((b) => b.id), ['b']);
      expect(store.favoriteBooks, isEmpty);
      expect(store.recentlyReadBooks, isEmpty);
      expect(File(doomed.filePath).existsSync(), isFalse);
      expect(counter.fullBookSelects, isEmpty);
    });

    test('still succeeds when the file is already gone', () async {
      final b = book('a');
      await seed(b);
      File(b.filePath).deleteSync();

      expect(await store.deleteBook('a'), isA<DbOk<void>>());
    });

    test(
      'a listed book whose row is already gone is dropped, as notFound',
      () async {
        await seed(book('a', isFavorite: 1, lastRead: DateTime(2026, 12, 3)));
        await seed(book('b'));
        await Future.wait([
          store.getBooks(),
          store.getFavoriteBooks(),
          store.getRecentlyReadBooks(),
        ]);
        expect(store.books, hasLength(2));
        // The row goes underneath the store, so its lists still show the book.
        expect(await database.deleteBook('a'), isA<DbOk<Object?>>());
        expect(store.books.map((b) => b.id), ['a', 'b']);

        final result = await store.deleteBook('a');

        expect(result, _failsWith(DbFailureReason.notFound));
        expect(store.books.map((b) => b.id), ['b']);
        expect(store.favoriteBooks, isEmpty);
        expect(store.recentlyReadBooks, isEmpty);
      },
    );

    test('any other failure leaves the lists as they were', () async {
      await seed(book('a'));
      await store.getBooks();
      await database.close();

      final result = await store.deleteBook('a');

      expect(result, _failsWith(DbFailureReason.unavailable));
      expect(store.books.map((b) => b.id), ['a']);
    });

    test('an absent id is notFound, and the bool adapter says false', () async {
      expect(
        await store.deleteBook('missing'),
        _failsWith(DbFailureReason.notFound),
      );
      expect(await DatabaseService.deleteBook('missing'), isFalse);
    });

    test('the bool adapter says true and deletes the file', () async {
      final b = book('a');
      await seed(b);

      expect(await DatabaseService.deleteBook('a'), isTrue);
      expect(File(b.filePath).existsSync(), isFalse);
    });
  });

  group('the other writes', () {
    test('updateLastRead moves the book to the front', () async {
      await seed(book('a', lastRead: DateTime(2026, 12, 1)));
      await seed(book('b', lastRead: DateTime(2026, 12, 2)));
      await Future.wait([
        store.getBooks(),
        store.getFavoriteBooks(),
        store.getRecentlyReadBooks(),
      ]);
      counter.clear();

      expect(await store.updateLastRead('a'), isA<DbOk<void>>());

      expect(store.recentlyReadBooks.map((b) => b.id), ['a', 'b']);
      expect(counter.fullBookSelects, isEmpty);
    });

    test('updateLastReadLocator stores the locator in place', () async {
      await seed(book('a'));
      await store.getBooks();

      expect(
        await store.updateLastReadLocator('a', '{"v":1}'),
        isA<DbOk<void>>(),
      );

      expect(store.books.single.lastReadLocator, '{"v":1}');
      expect(store.recentlyReadBooks, isEmpty);
    });
  });
}
