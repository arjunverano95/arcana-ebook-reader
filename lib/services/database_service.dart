import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/database/content_hash.dart';
import 'package:arcana_ebook_reader/database/database.dart' as db;
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/formats/formats.dart' show convertedPathFor;
import 'package:arcana_ebook_reader/import/library_dirs.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/util/log.dart';
import 'package:drift/drift.dart' show Value;

/// The app's database calls. Every call returns a [DbResult] carrying the
/// reason when it fails, except [deleteBook], which keeps a bool for the
/// callers that were written against it.
class DatabaseService {
  static const _tag = 'DatabaseService';

  static db.AppDatabase? _database;
  static db.AppDatabase get database => _database!;

  static Future<void> initialize([db.AppDatabase? database]) async {
    _database = database ?? db.AppDatabase();
    logInfo(_tag, 'Database initialized successfully');
  }

  static Future<void> close() async {
    await _database?.close();
    logInfo(_tag, 'Database closed successfully');
  }

  // Book operations

  /// Adds [book]. A missing `contentHash` is computed from the file, so no row
  /// lands unhashed. A second book with the same content fails with
  /// [DbFailureReason.duplicate]; the title is stored as given.
  static Future<DbResult<void>> addBook(Book book) async {
    final contentHash =
        book.contentHash ?? await contentHashOfFile(book.filePath);
    final cover = book.coverImageData;
    final bookData = db.BooksCompanion.insert(
      id: book.id,
      title: book.title,
      author: book.author,
      lastRead: Value(book.lastRead),
      addedDate: book.addedDate,
      isFavorite: book.isFavorite,
      filePath: book.filePath,
      fileType: book.fileType,
      fileSize: book.fileSize,
      lastReadLocator: book.lastReadLocator,
      coverImageData: Value(
        cover.isEmpty
            ? null
            : cover is Uint8List
            ? cover
            : Uint8List.fromList(cover),
      ),
      totalPages: Value(book.totalPages),
      currentPage: Value(book.currentPage),
      progressPercent: Value(book.progressPercent),
      description: Value(book.description),
      isbn: Value(book.isbn),
      publisher: Value(book.publisher),
      publishDate: Value(book.publishDate),
      language: Value(book.language),
      readingTime: Value(book.readingTime),
      contentHash: Value(contentHash),
      converterVersion: Value(book.converterVersion),
    );

    final result = await database.insertBook(bookData);
    if (result is DbFailure) {
      logError(_tag, 'Error adding book: $result');
    }
    return result;
  }

  /// Deletes the book's row, then its file, and then its converted EPUB when
  /// it has one. The files are removed after the commit and on a best effort:
  /// the row is gone either way, so a missing or undeletable file does not fail
  /// the result.
  ///
  /// The converted folder is [convertedDir], or the app's own when null, and it
  /// is resolved only for a converted book, so deleting any other book never
  /// reaches `path_provider`.
  static Future<DbResult<void>> removeBook(
    String id, {
    Directory? convertedDir,
  }) async {
    final result = await database.deleteBook(id);
    switch (result) {
      case DbOk(:final value):
        await _deleteFileQuietly(value.filePath);
        final hash = value.contentHash;
        final version = value.converterVersion;
        if (hash != null && version != null) {
          try {
            final dir = convertedDir ?? await convertedDirectory();
            await _deleteFileQuietly(
              convertedPathFor(hash, version, booksDir: dir.path),
            );
          } catch (error, stack) {
            logError(_tag, error, stack);
          }
        }
        return const DbOk(null);
      case DbFailure(:final reason, :final cause):
        logError(_tag, 'Error deleting book: $result');
        return DbFailure(reason, cause);
    }
  }

  /// A bool over [removeBook], for callers typed against `Future<bool>`; the
  /// store uses [removeBook].
  static Future<bool> deleteBook(String id) async =>
      (await removeBook(id)) is DbOk;

  /// The id of the book whose content hash is [hash], or [DbOk] of null when
  /// no book has it.
  static Future<DbResult<String?>> findBookIdByContentHash(String hash) =>
      guardDb(() => database.bookIdForContentHash(hash));

  static Future<DbResult<Book>> getBook(String id) async {
    final result = await guardDb(() => database.getBook(id));
    return switch (result) {
      DbOk(value: final row?) => DbOk(_convertToBook(row)),
      DbOk() => const DbFailure(DbFailureReason.notFound),
      DbFailure(:final reason, :final cause) => DbFailure(reason, cause),
    };
  }

  static Future<DbResult<List<Book>>> getAllBooks() =>
      _books(() => database.getAllBooks());

  static Future<DbResult<List<Book>>> getFavoriteBooks() =>
      _books(() => database.getFavoriteBooks());

  static Future<DbResult<List<Book>>> getRecentlyReadBooks({int limit = 10}) =>
      _books(() => database.getRecentlyReadBooks(limit: limit));

  static Future<DbResult<void>> setFavorite(String id, bool favorite) =>
      database.setFavorite(id, favorite);

  /// Flips the book's favorite flag, writing only `isFavorite`.
  static Future<DbResult<void>> updateFavorite(String id) async {
    final book = await getBook(id);
    switch (book) {
      case DbOk(:final value):
        return setFavorite(id, value.isFavorite != 1);
      case DbFailure(:final reason, :final cause):
        return DbFailure(reason, cause);
    }
  }

  static Future<DbResult<void>> savePosition(
    String id,
    ReadingPosition position,
  ) => database.savePosition(id, position);

  static Future<DbResult<void>> updateLastRead(String id) =>
      _writeOne(() => database.updateLastRead(id));

  static Future<DbResult<void>> updateLastReadLocator(
    String id,
    String locator,
  ) => _writeOne(() => database.updateLastReadLocator(id, locator));

  // Reading session operations
  static Future<DbResult<int>> startReadingSession(String bookId) {
    return guardDb(() {
      final session = db.ReadingSessionsCompanion.insert(
        bookId: bookId,
        startTime: DateTime.now(),
        pagesRead: 0,
        durationMinutes: 0,
      );
      return database.insertReadingSession(session);
    });
  }

  static Future<DbResult<void>> endReadingSession(
    int sessionId,
    int pagesRead,
    int durationMinutes,
  ) {
    return guardDb(() async {
      await database.endReadingSession(
        sessionId,
        DateTime.now(),
        pagesRead,
        durationMinutes,
      );
    });
  }

  // Bookmark operations
  static Future<DbResult<int>> addBookmark({
    required String bookId,
    required ReadingPosition position,
    required String title,
    String? notes,
  }) => database.addBookmark(
    bookId: bookId,
    position: position,
    title: title,
    notes: notes,
  );

  static Future<DbResult<void>> removeBookmark(int bookmarkId) =>
      database.removeBookmark(bookmarkId);

  static Future<DbResult<List<db.Bookmark>>> bookmarksFor(String bookId) =>
      guardDb(() => database.bookmarksFor(bookId));

  static Future<DbResult<db.Bookmark?>> bookmarkAt(
    String bookId,
    ReadingPosition position,
  ) => guardDb(() => database.bookmarkAt(bookId, position));

  // Search operations
  static Future<DbResult<List<Book>>> searchBooks(String query) =>
      _books(() => database.searchBooks(query));

  // Statistics
  static Future<DbResult<int>> getTotalBooks() =>
      guardDb(() => database.getTotalBooks());

  static Future<DbResult<int>> getTotalReadingTime() =>
      guardDb(() => database.getTotalReadingTime());

  static Future<DbResult<List<Book>>> getMostReadBooks({int limit = 10}) =>
      _books(() => database.getMostReadBooks(limit: limit));

  static Future<DbResult<List<Book>>> _books(
    Future<List<db.Book>> Function() read,
  ) async {
    final result = await guardDb(read);
    return switch (result) {
      DbOk(:final value) => DbOk(value.map(_convertToBook).toList()),
      DbFailure(:final reason, :final cause) => DbFailure(reason, cause),
    };
  }

  /// Runs a write aimed at one row; no row affected is
  /// [DbFailureReason.notFound].
  static Future<DbResult<void>> _writeOne(Future<int> Function() write) async {
    final result = await guardDb(write);
    return switch (result) {
      DbOk(value: 0) => const DbFailure(DbFailureReason.notFound),
      DbOk() => const DbOk(null),
      DbFailure(:final reason, :final cause) => DbFailure(reason, cause),
    };
  }

  static Future<void> _deleteFileQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (error) {
      logError(_tag, 'Could not delete the book file: $error');
    }
  }

  // Helper method to convert Drift Book data to our Book model
  static Book _convertToBook(db.Book bookData) {
    return Book(
      id: bookData.id,
      title: bookData.title,
      author: bookData.author,
      lastRead: bookData.lastRead,
      addedDate: bookData.addedDate,
      isFavorite: bookData.isFavorite,
      filePath: bookData.filePath,
      fileType: bookData.fileType,
      fileSize: bookData.fileSize,
      lastReadLocator: bookData.lastReadLocator,
      coverImageData: bookData.coverImageData ?? const <int>[],
      totalPages: bookData.totalPages,
      currentPage: bookData.currentPage,
      progressPercent: bookData.progressPercent,
      description: bookData.description,
      isbn: bookData.isbn,
      publisher: bookData.publisher,
      publishDate: bookData.publishDate,
      language: bookData.language,
      readingTime: bookData.readingTime,
      contentHash: bookData.contentHash,
      converterVersion: bookData.converterVersion,
    );
  }
}
