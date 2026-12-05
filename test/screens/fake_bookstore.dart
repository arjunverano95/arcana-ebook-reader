import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:mobx/mobx.dart';

/// A [Bookstore] with no database behind it, for screen tests.
///
/// The actions the Library calls edit [books] the way the real store does, and
/// record what they were asked. Nothing here touches disk, so it runs under
/// the fake clock of `testWidgets`.
class FakeBookstore extends Bookstore {
  FakeBookstore({List<Book> books = const <Book>[]}) {
    runInAction(() => this.books = List<Book>.of(books));
  }

  /// What [deleteBook] answers. A failure leaves [books] as they were.
  DbResult<void> deleteResult = const DbOk<void>(null);

  /// What [setFavorite] answers. A failure leaves [books] as they were.
  DbResult<void> favoriteResult = const DbOk<void>(null);

  /// The ids [deleteBook] was called with.
  final List<String> deletedIds = <String>[];

  /// The calls [setFavorite] got, as (id, favorite).
  final List<(String, bool)> favoriteCalls = <(String, bool)>[];

  /// How many times a full reload was asked for.
  int getBooksCalls = 0;

  /// Replaces the books and the loading flag, as a load would.
  void seed(List<Book> next, {bool loading = false}) {
    runInAction(() {
      books = List<Book>.of(next);
      isLoading = loading;
    });
  }

  @override
  Future<void> getBooks() async {
    getBooksCalls++;
  }

  @override
  Future<DbResult<void>> addBook(Book book) async {
    runInAction(() => books = <Book>[...books, book]);
    return const DbOk<void>(null);
  }

  @override
  Future<DbResult<void>> deleteBook(String id) async {
    deletedIds.add(id);
    if (deleteResult is! DbOk<void>) return deleteResult;
    runInAction(() {
      books = books.where((Book book) => book.id != id).toList();
    });
    return deleteResult;
  }

  @override
  Future<DbResult<void>> setFavorite(String id, bool favorite) async {
    favoriteCalls.add((id, favorite));
    if (favoriteResult is! DbOk<void>) return favoriteResult;
    runInAction(() {
      books = <Book>[
        for (final Book book in books)
          if (book.id == id)
            book.copyWith(isFavorite: favorite ? 1 : 0)
          else
            book,
      ];
    });
    return favoriteResult;
  }
}
