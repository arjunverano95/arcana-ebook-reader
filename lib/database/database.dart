import 'dart:io';

import 'package:arcana_ebook_reader/database/content_hash.dart';
import 'package:arcana_ebook_reader/database/database.steps.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

@TableIndex(name: 'books_content_hash', columns: {#contentHash}, unique: true)
class Books extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get author => text()();
  DateTimeColumn get lastRead => dateTime().nullable()();
  DateTimeColumn get addedDate => dateTime()();
  IntColumn get isFavorite => integer()();
  TextColumn get filePath => text()();
  TextColumn get fileType => text()();
  IntColumn get fileSize => integer()();
  TextColumn get lastReadLocator => text()();
  BlobColumn get coverImageData => blob().nullable()();
  IntColumn get totalPages => integer().nullable()();
  IntColumn get currentPage => integer().nullable()();

  /// Overall progress through the book as a fraction, 0.0 to 1.0 (not a
  /// percentage, despite the name).
  RealColumn get progressPercent => real().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get isbn => text().nullable()();
  TextColumn get publisher => text().nullable()();
  DateTimeColumn get publishDate => dateTime().nullable()();
  TextColumn get language => text().nullable()();
  IntColumn get readingTime => integer().nullable()(); // in minutes

  /// Lowercase hex SHA-256 of the whole file, the duplicate key. Unique, but
  /// null is allowed (and repeatable) for a row whose file could not be read.
  TextColumn get contentHash => text().nullable()();

  /// The converter version that produced the stored file, null when the book
  /// was not converted.
  IntColumn get converterVersion => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class ReadingSessions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get bookId => text().references(Books, #id)();
  DateTimeColumn get startTime => dateTime()();
  DateTimeColumn get endTime => dateTime().nullable()();
  IntColumn get pagesRead => integer()();
  IntColumn get durationMinutes => integer()();
  TextColumn get notes => text().nullable()();
}

class Bookmarks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get bookId => text().references(Books, #id)();
  TextColumn get title => text()();
  TextColumn get locator => text()();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get notes => text().nullable()();
  IntColumn get pageNumber => integer().nullable()();
}

class Tags extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().unique()();
  TextColumn get color => text().nullable()();
}

class BookTags extends Table {
  TextColumn get bookId => text().references(Books, #id)();
  IntColumn get tagId => integer().references(Tags, #id)();

  @override
  Set<Column> get primaryKey => {bookId, tagId};
}

/// What [AppDatabase.deleteBook] removed, so the caller can delete the files
/// after the commit.
class DeletedBook {
  const DeletedBook(this.filePath, this.contentHash, this.converterVersion);

  final String filePath;
  final String? contentHash;
  final int? converterVersion;
}

@DriftDatabase(tables: [Books, ReadingSessions, Bookmarks, Tags, BookTags])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? e]) : super(e ?? _openConnection());

  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (Migrator m) async {
        await m.createAll();
      },
      onUpgrade: stepByStep(from1To2: _from1To2),
      beforeOpen: (OpeningDetails details) async {
        await customStatement('PRAGMA foreign_keys = ON');
      },
    );
  }

  /// Schema 1 → 2: adds `contentHash`, hashed from each row's file, and
  /// `converterVersion`, and lets `coverImageData` be null. Every row and every
  /// existing cover is kept.
  ///
  /// Not wrapped in a transaction: drift runs it before `beforeOpen` and
  /// outside one, and `alterTable` can turn foreign keys off only outside one.
  Future<void> _from1To2(Migrator m, Schema2 schema) async {
    // Oldest first, so the oldest row of a duplicate set keeps the hash and
    // every later row with the same hash gets null; the unique index then
    // builds without dropping a row. A missing file also gets null.
    final rows = await customSelect(
      'SELECT id, file_path FROM books ORDER BY added_date, id',
    ).get();
    final hashById = <String, String>{};
    final seen = <String>{};
    for (final row in rows) {
      final hash = await contentHashOfFile(row.read<String>('file_path'));
      if (hash != null && seen.add(hash)) {
        hashById[row.read<String>('id')] = hash;
      }
    }

    // The rebuild adds both columns as null and drops NOT NULL from
    // cover_image_data; existing cover blobs are copied across unchanged.
    await m.alterTable(
      TableMigration(
        schema.books,
        newColumns: [schema.books.contentHash, schema.books.converterVersion],
      ),
    );

    for (final MapEntry(key: id, value: hash) in hashById.entries) {
      await customStatement('UPDATE books SET content_hash = ? WHERE id = ?', [
        hash,
        id,
      ]);
    }

    await m.createIndex(schema.booksContentHash);
  }

  // Book operations
  Future<List<Book>> getAllBooks() => select(books).get();

  Future<List<Book>> getFavoriteBooks() =>
      (select(books)..where((b) => b.isFavorite.equals(1))).get();

  Future<List<Book>> getRecentlyReadBooks({int limit = 10}) =>
      (select(books)
            ..where((b) => b.lastRead.isNotNull())
            ..orderBy([(b) => OrderingTerm.desc(b.lastRead)])
            ..limit(limit))
          .get();

  Future<Book?> getBook(String id) =>
      (select(books)..where((b) => b.id.equals(id))).getSingleOrNull();

  /// The id of the book whose content hash is [hash], or null when none has it.
  Future<String?> bookIdForContentHash(String hash) =>
      (select(books)
            ..where((b) => b.contentHash.equals(hash))
            ..limit(1))
          .map((b) => b.id)
          .getSingleOrNull();

  Future<bool> bookExists(String id) =>
      (select(books)..where((b) => b.id.equals(id))).getSingleOrNull().then(
        (book) => book != null,
      );

  /// Inserts [book]. A second row with the same `contentHash` fails with
  /// [DbFailureReason.duplicate]; rows that only share a title both insert.
  Future<DbResult<void>> insertBook(BooksCompanion book) => guardDb(() async {
    await into(books).insert(book);
  });

  Future<bool> updateBook(BooksCompanion book) => update(books).replace(book);

  /// Deletes the book and every row that references it (bookmarks, reading
  /// sessions, tag links) in one transaction. Deletes no files: the caller
  /// does that with the returned paths once this has committed.
  Future<DbResult<DeletedBook>> deleteBook(String id) async {
    final result = await guardDb(
      () => transaction(() async {
        final book = await getBook(id);
        if (book == null) return null;
        await (delete(bookmarks)..where((b) => b.bookId.equals(id))).go();
        await (delete(readingSessions)..where((s) => s.bookId.equals(id))).go();
        await (delete(bookTags)..where((bt) => bt.bookId.equals(id))).go();
        await (delete(books)..where((b) => b.id.equals(id))).go();
        return DeletedBook(
          book.filePath,
          book.contentHash,
          book.converterVersion,
        );
      }),
    );
    return switch (result) {
      DbOk(value: final deleted?) => DbOk(deleted),
      DbOk() => const DbFailure(DbFailureReason.notFound),
      DbFailure(:final reason, :final cause) => DbFailure(reason, cause),
    };
  }

  /// Writes only `isFavorite` (1 or 0).
  Future<DbResult<void>> setFavorite(String id, bool favorite) => _writeOne(
    () => (update(books)..where((b) => b.id.equals(id))).write(
      BooksCompanion(isFavorite: Value(favorite ? 1 : 0)),
    ),
  );

  /// Saves where the reader is in one UPDATE: the encoded locator, the
  /// overall fraction when the position has one, the page and page count for
  /// a page position, and the last-read time.
  Future<DbResult<void>> savePosition(
    String id,
    ReadingPosition position, {
    DateTime? now,
  }) => _writeOne(
    () => (update(books)..where((b) => b.id.equals(id))).write(
      BooksCompanion(
        lastReadLocator: Value(position.encode()),
        progressPercent: Value.absentIfNull(
          position.totalProgression?.clamp(0.0, 1.0).toDouble(),
        ),
        currentPage: Value.absentIfNull(position.page),
        totalPages: Value.absentIfNull(position.pageCount),
        lastRead: Value(now ?? DateTime.now()),
      ),
    ),
  );

  Future<int> updateLastRead(String id) =>
      (update(books)..where((b) => b.id.equals(id))).write(
        BooksCompanion(lastRead: Value(DateTime.now())),
      );

  Future<int> updateLastReadLocator(String id, String locator) =>
      (update(books)..where((b) => b.id.equals(id))).write(
        BooksCompanion(lastReadLocator: Value(locator)),
      );

  // Reading session operations
  Future<int> insertReadingSession(ReadingSessionsCompanion session) =>
      into(readingSessions).insert(session);

  Future<List<ReadingSession>> getReadingSessions(String bookId) =>
      (select(readingSessions)
            ..where((s) => s.bookId.equals(bookId))
            ..orderBy([(s) => OrderingTerm.desc(s.startTime)]))
          .get();

  Future<ReadingSession?> getCurrentSession(String bookId) =>
      (select(readingSessions)
            ..where((s) => s.bookId.equals(bookId) & s.endTime.isNull()))
          .getSingleOrNull();

  Future<int> endReadingSession(
    int sessionId,
    DateTime endTime,
    int pagesRead,
    int durationMinutes,
  ) => (update(readingSessions)..where((s) => s.id.equals(sessionId))).write(
    ReadingSessionsCompanion(
      endTime: Value(endTime),
      pagesRead: Value(pagesRead),
      durationMinutes: Value(durationMinutes),
    ),
  );

  // Bookmark operations

  /// Adds a bookmark at [position] and returns its id. An unknown [bookId]
  /// fails with [DbFailureReason.constraint].
  Future<DbResult<int>> addBookmark({
    required String bookId,
    required ReadingPosition position,
    required String title,
    String? notes,
    DateTime? createdAt,
  }) => guardDb(
    () => into(bookmarks).insert(
      BookmarksCompanion.insert(
        bookId: bookId,
        title: title,
        locator: position.encode(),
        createdAt: createdAt ?? DateTime.now(),
        notes: Value(notes),
        pageNumber: Value(position.page),
      ),
    ),
  );

  Future<DbResult<void>> removeBookmark(int id) =>
      _writeOne(() => (delete(bookmarks)..where((b) => b.id.equals(id))).go());

  /// The book's bookmarks, newest first.
  Future<List<Bookmark>> bookmarksFor(String bookId) =>
      (select(bookmarks)
            ..where((b) => b.bookId.equals(bookId))
            ..orderBy([
              (b) => OrderingTerm.desc(b.createdAt),
              (b) => OrderingTerm.desc(b.id),
            ]))
          .get();

  /// The bookmark at the same place as [position], or null. Compares places,
  /// not stored strings, so a re-encoded position still matches.
  Future<Bookmark?> bookmarkAt(String bookId, ReadingPosition position) async {
    for (final bookmark in await bookmarksFor(bookId)) {
      final place = ReadingPosition.decode(bookmark.locator);
      if (place != null && place.samePlace(position)) return bookmark;
    }
    return null;
  }

  // Tag operations
  Future<List<Tag>> getAllTags() => select(tags).get();

  Future<int> insertTag(TagsCompanion tag) => into(tags).insert(tag);

  /// Deletes the tag and its links to books in one transaction.
  Future<int> deleteTag(int tagId) => transaction(() async {
    await (delete(bookTags)..where((bt) => bt.tagId.equals(tagId))).go();
    return (delete(tags)..where((t) => t.id.equals(tagId))).go();
  });

  Future<List<Tag>> getBookTags(String bookId) {
    final query = select(tags).join([
      innerJoin(bookTags, bookTags.tagId.equalsExp(tags.id)),
    ])..where(bookTags.bookId.equals(bookId));
    return query.map((row) => row.readTable(tags)).get();
  }

  Future<int> addTagToBook(String bookId, int tagId) => into(
    bookTags,
  ).insert(BookTagsCompanion(bookId: Value(bookId), tagId: Value(tagId)));

  Future<int> removeTagFromBook(String bookId, int tagId) => (delete(
    bookTags,
  )..where((bt) => bt.bookId.equals(bookId) & bt.tagId.equals(tagId))).go();

  // Search operations
  Future<List<Book>> searchBooks(String query) => (select(
    books,
  )..where((b) => b.title.contains(query) | b.author.contains(query))).get();

  Future<List<Book>> getBooksByTag(int tagId) {
    final query = select(books).join([
      innerJoin(bookTags, bookTags.bookId.equalsExp(books.id)),
    ])..where(bookTags.tagId.equals(tagId));
    return query.map((row) => row.readTable(books)).get();
  }

  // Statistics
  Future<int> getTotalBooks() async {
    final count = books.id.count();
    final row = await (selectOnly(books)..addColumns([count])).getSingle();
    return row.read(count) ?? 0;
  }

  Future<int> getTotalReadingTime() =>
      (select(
        readingSessions,
      )..where((s) => s.durationMinutes.isNotNull())).get().then(
        (sessions) => sessions.fold<int>(
          0,
          (sum, session) => sum + (session.durationMinutes),
        ),
      );

  Future<List<Book>> getMostReadBooks({int limit = 10}) =>
      (select(books)
            ..where((b) => b.readingTime.isNotNull())
            ..orderBy([(b) => OrderingTerm.desc(b.readingTime)])
            ..limit(limit))
          .get();

  /// Runs a write aimed at one row; no row affected is
  /// [DbFailureReason.notFound].
  Future<DbResult<void>> _writeOne(Future<int> Function() write) async {
    final result = await guardDb(write);
    return switch (result) {
      DbOk(value: 0) => const DbFailure(DbFailureReason.notFound),
      DbOk() => const DbOk(null),
      DbFailure(:final reason, :final cause) => DbFailure(reason, cause),
    };
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'arcana_ebook_reader.db'));
    return NativeDatabase.createInBackground(file);
  });
}
