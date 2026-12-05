import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:mobx/mobx.dart';

part 'bookstore.g.dart';

/// How many books the recently read list holds, the same as the service's
/// default `getRecentlyReadBooks` limit.
const _recentlyReadLimit = 10;

class Bookstore = BookstoreBase with _$Bookstore;

abstract class BookstoreBase with Store {
  @observable
  List<Book> books = [];

  @observable
  List<Book> favoriteBooks = [];

  @observable
  List<Book> recentlyReadBooks = [];

  @observable
  bool isLoading = false;

  /// Why the last full load failed, or null when it succeeded. The lists keep
  /// their previous content on a failure.
  @observable
  DbFailureReason? loadError;

  /// An import is running.
  @observable
  bool isImporting = false;

  /// How many files the current or last import holds.
  @observable
  int importTotal = 0;

  /// How many files of the current or last import have finished.
  @observable
  int importDone = 0;

  /// The file being imported now, or null when no import is running.
  @observable
  String? importCurrentFile;

  /// The outcomes of the current or last import, in pick order. They stay
  /// after the import ends, for the summary, and reset when the next starts.
  @observable
  List<ImportOutcome> importOutcomes = const [];

  @action
  Future<void> getBooks() async {
    isLoading = true;
    try {
      final result = await DatabaseService.getAllBooks();
      switch (result) {
        case DbOk(:final value):
          books = value;
          loadError = null;
        case DbFailure(:final reason):
          loadError = reason;
      }
    } finally {
      isLoading = false;
    }
  }

  @action
  Future<void> getFavoriteBooks() async {
    final result = await DatabaseService.getFavoriteBooks();
    switch (result) {
      case DbOk(:final value):
        favoriteBooks = value;
        loadError = null;
      case DbFailure(:final reason):
        loadError = reason;
    }
  }

  @action
  Future<void> getRecentlyReadBooks() async {
    final result = await DatabaseService.getRecentlyReadBooks();
    switch (result) {
      case DbOk(:final value):
        recentlyReadBooks = value;
        loadError = null;
      case DbFailure(:final reason):
        loadError = reason;
    }
  }

  @action
  Future<DbResult<void>> addBook(Book book) async {
    final result = await DatabaseService.addBook(book);
    if (result is! DbOk<void>) return result;
    return _replaceBook(book.id);
  }

  @action
  Future<DbResult<void>> deleteBook(String id) async {
    final result = await DatabaseService.removeBook(id);
    // A book whose row is already gone is as removed as one just deleted: the
    // lists drop it, and the caller still gets the notFound.
    final gone =
        result is DbFailure<void> && result.reason == DbFailureReason.notFound;
    if (result is! DbOk<void> && !gone) return result;
    runInAction(() {
      books = _without(books, id);
      favoriteBooks = _without(favoriteBooks, id);
      recentlyReadBooks = _without(recentlyReadBooks, id);
    });
    return result;
  }

  @action
  Future<DbResult<void>> setFavorite(String id, bool favorite) async {
    final result = await DatabaseService.setFavorite(id, favorite);
    if (result is! DbOk<void>) return result;
    return _replaceBook(id);
  }

  @action
  Future<DbResult<void>> toggleFavorite(String id) async {
    final result = await DatabaseService.updateFavorite(id);
    if (result is! DbOk<void>) return result;
    return _replaceBook(id);
  }

  @action
  Future<DbResult<void>> savePosition(
    String bookId,
    ReadingPosition position,
  ) async {
    final result = await DatabaseService.savePosition(bookId, position);
    if (result is! DbOk<void>) return result;
    return _replaceBook(bookId, moveToFront: true);
  }

  @action
  Future<DbResult<void>> updateLastRead(String id) async {
    final result = await DatabaseService.updateLastRead(id);
    if (result is! DbOk<void>) return result;
    return _replaceBook(id, moveToFront: true);
  }

  @action
  Future<DbResult<void>> updateLastReadLocator(
    String id,
    String locator,
  ) async {
    final result = await DatabaseService.updateLastReadLocator(id, locator);
    if (result is! DbOk<void>) return result;
    return _replaceBook(id);
  }

  /// Imports [files] one at a time through [service], so the import counts
  /// move per file. [service]'s `addBook` should be this store's [addBook]:
  /// each added book then reaches [books], which Library and Home observe, as
  /// it lands, with no full reload. An empty list, or a call while an import
  /// is already running, returns an empty list and changes nothing.
  @action
  Future<List<ImportOutcome>> importFiles(
    List<PlatformFile> files,
    ImportService service,
  ) async {
    if (files.isEmpty || isImporting) return const [];
    runInAction(() {
      isImporting = true;
      importTotal = files.length;
      importDone = 0;
      importOutcomes = const [];
      importCurrentFile = files.first.name;
    });
    try {
      for (final file in files) {
        runInAction(() => importCurrentFile = file.name);
        final outcome = (await service.importPicked([file])).single;
        runInAction(() {
          importOutcomes = [...importOutcomes, outcome];
          importDone = importDone + 1;
        });
      }
    } finally {
      runInAction(() {
        isImporting = false;
        importCurrentFile = null;
      });
    }
    return importOutcomes;
  }

  /// Re-reads one book (a single SELECT by id) and swaps it into the lists.
  /// The lists are assigned new values, never edited in place, because MobX
  /// notifies on assignment. A failed re-read is returned, though the write
  /// before it has already landed.
  Future<DbResult<void>> _replaceBook(
    String id, {
    bool moveToFront = false,
  }) async {
    final result = await DatabaseService.getBook(id);
    switch (result) {
      case DbFailure(:final reason, :final cause):
        return DbFailure(reason, cause);
      case DbOk(value: final book):
        runInAction(() {
          books = _replaced(books, book);
          favoriteBooks = book.isFavorite == 1
              ? _replaced(favoriteBooks, book)
              : _without(favoriteBooks, id);
          recentlyReadBooks = _recentlyRead(book, moveToFront);
        });
        return const DbOk(null);
    }
  }

  List<Book> _recentlyRead(Book book, bool moveToFront) {
    final current = recentlyReadBooks;
    if (moveToFront) {
      return [
        book,
        ..._without(current, book.id),
      ].take(_recentlyReadLimit).toList();
    }
    if (current.any((b) => b.id == book.id)) return _replaced(current, book);
    if (book.lastRead == null) return current;
    return [...current, book].take(_recentlyReadLimit).toList();
  }

  /// [list] with [book] in place of the one with its id, or at the end when
  /// it is not there.
  List<Book> _replaced(List<Book> list, Book book) {
    final index = list.indexWhere((b) => b.id == book.id);
    if (index < 0) return [...list, book];
    return [...list]..[index] = book;
  }

  List<Book> _without(List<Book> list, String id) =>
      list.where((b) => b.id != id).toList();
}
