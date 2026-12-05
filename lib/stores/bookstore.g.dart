// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'bookstore.dart';

// **************************************************************************
// StoreGenerator
// **************************************************************************

// ignore_for_file: non_constant_identifier_names, unnecessary_brace_in_string_interps, unnecessary_lambdas, prefer_expression_function_bodies, lines_longer_than_80_chars, avoid_as, avoid_annotating_with_dynamic, no_leading_underscores_for_local_identifiers

mixin _$Bookstore on BookstoreBase, Store {
  late final _$booksAtom = Atom(name: 'BookstoreBase.books', context: context);

  @override
  List<Book> get books {
    _$booksAtom.reportRead();
    return super.books;
  }

  @override
  set books(List<Book> value) {
    _$booksAtom.reportWrite(value, super.books, () {
      super.books = value;
    });
  }

  late final _$favoriteBooksAtom = Atom(
    name: 'BookstoreBase.favoriteBooks',
    context: context,
  );

  @override
  List<Book> get favoriteBooks {
    _$favoriteBooksAtom.reportRead();
    return super.favoriteBooks;
  }

  @override
  set favoriteBooks(List<Book> value) {
    _$favoriteBooksAtom.reportWrite(value, super.favoriteBooks, () {
      super.favoriteBooks = value;
    });
  }

  late final _$recentlyReadBooksAtom = Atom(
    name: 'BookstoreBase.recentlyReadBooks',
    context: context,
  );

  @override
  List<Book> get recentlyReadBooks {
    _$recentlyReadBooksAtom.reportRead();
    return super.recentlyReadBooks;
  }

  @override
  set recentlyReadBooks(List<Book> value) {
    _$recentlyReadBooksAtom.reportWrite(value, super.recentlyReadBooks, () {
      super.recentlyReadBooks = value;
    });
  }

  late final _$isLoadingAtom = Atom(
    name: 'BookstoreBase.isLoading',
    context: context,
  );

  @override
  bool get isLoading {
    _$isLoadingAtom.reportRead();
    return super.isLoading;
  }

  @override
  set isLoading(bool value) {
    _$isLoadingAtom.reportWrite(value, super.isLoading, () {
      super.isLoading = value;
    });
  }

  late final _$loadErrorAtom = Atom(
    name: 'BookstoreBase.loadError',
    context: context,
  );

  @override
  DbFailureReason? get loadError {
    _$loadErrorAtom.reportRead();
    return super.loadError;
  }

  @override
  set loadError(DbFailureReason? value) {
    _$loadErrorAtom.reportWrite(value, super.loadError, () {
      super.loadError = value;
    });
  }

  late final _$isImportingAtom = Atom(
    name: 'BookstoreBase.isImporting',
    context: context,
  );

  @override
  bool get isImporting {
    _$isImportingAtom.reportRead();
    return super.isImporting;
  }

  @override
  set isImporting(bool value) {
    _$isImportingAtom.reportWrite(value, super.isImporting, () {
      super.isImporting = value;
    });
  }

  late final _$importTotalAtom = Atom(
    name: 'BookstoreBase.importTotal',
    context: context,
  );

  @override
  int get importTotal {
    _$importTotalAtom.reportRead();
    return super.importTotal;
  }

  @override
  set importTotal(int value) {
    _$importTotalAtom.reportWrite(value, super.importTotal, () {
      super.importTotal = value;
    });
  }

  late final _$importDoneAtom = Atom(
    name: 'BookstoreBase.importDone',
    context: context,
  );

  @override
  int get importDone {
    _$importDoneAtom.reportRead();
    return super.importDone;
  }

  @override
  set importDone(int value) {
    _$importDoneAtom.reportWrite(value, super.importDone, () {
      super.importDone = value;
    });
  }

  late final _$importCurrentFileAtom = Atom(
    name: 'BookstoreBase.importCurrentFile',
    context: context,
  );

  @override
  String? get importCurrentFile {
    _$importCurrentFileAtom.reportRead();
    return super.importCurrentFile;
  }

  @override
  set importCurrentFile(String? value) {
    _$importCurrentFileAtom.reportWrite(value, super.importCurrentFile, () {
      super.importCurrentFile = value;
    });
  }

  late final _$importOutcomesAtom = Atom(
    name: 'BookstoreBase.importOutcomes',
    context: context,
  );

  @override
  List<ImportOutcome> get importOutcomes {
    _$importOutcomesAtom.reportRead();
    return super.importOutcomes;
  }

  @override
  set importOutcomes(List<ImportOutcome> value) {
    _$importOutcomesAtom.reportWrite(value, super.importOutcomes, () {
      super.importOutcomes = value;
    });
  }

  late final _$getBooksAsyncAction = AsyncAction(
    'BookstoreBase.getBooks',
    context: context,
  );

  @override
  Future<void> getBooks() {
    return _$getBooksAsyncAction.run(() => super.getBooks());
  }

  late final _$getFavoriteBooksAsyncAction = AsyncAction(
    'BookstoreBase.getFavoriteBooks',
    context: context,
  );

  @override
  Future<void> getFavoriteBooks() {
    return _$getFavoriteBooksAsyncAction.run(() => super.getFavoriteBooks());
  }

  late final _$getRecentlyReadBooksAsyncAction = AsyncAction(
    'BookstoreBase.getRecentlyReadBooks',
    context: context,
  );

  @override
  Future<void> getRecentlyReadBooks() {
    return _$getRecentlyReadBooksAsyncAction.run(
      () => super.getRecentlyReadBooks(),
    );
  }

  late final _$addBookAsyncAction = AsyncAction(
    'BookstoreBase.addBook',
    context: context,
  );

  @override
  Future<DbResult<void>> addBook(Book book) {
    return _$addBookAsyncAction.run(() => super.addBook(book));
  }

  late final _$deleteBookAsyncAction = AsyncAction(
    'BookstoreBase.deleteBook',
    context: context,
  );

  @override
  Future<DbResult<void>> deleteBook(String id) {
    return _$deleteBookAsyncAction.run(() => super.deleteBook(id));
  }

  late final _$setFavoriteAsyncAction = AsyncAction(
    'BookstoreBase.setFavorite',
    context: context,
  );

  @override
  Future<DbResult<void>> setFavorite(String id, bool favorite) {
    return _$setFavoriteAsyncAction.run(() => super.setFavorite(id, favorite));
  }

  late final _$toggleFavoriteAsyncAction = AsyncAction(
    'BookstoreBase.toggleFavorite',
    context: context,
  );

  @override
  Future<DbResult<void>> toggleFavorite(String id) {
    return _$toggleFavoriteAsyncAction.run(() => super.toggleFavorite(id));
  }

  late final _$savePositionAsyncAction = AsyncAction(
    'BookstoreBase.savePosition',
    context: context,
  );

  @override
  Future<DbResult<void>> savePosition(String bookId, ReadingPosition position) {
    return _$savePositionAsyncAction.run(
      () => super.savePosition(bookId, position),
    );
  }

  late final _$updateLastReadAsyncAction = AsyncAction(
    'BookstoreBase.updateLastRead',
    context: context,
  );

  @override
  Future<DbResult<void>> updateLastRead(String id) {
    return _$updateLastReadAsyncAction.run(() => super.updateLastRead(id));
  }

  late final _$updateLastReadLocatorAsyncAction = AsyncAction(
    'BookstoreBase.updateLastReadLocator',
    context: context,
  );

  @override
  Future<DbResult<void>> updateLastReadLocator(String id, String locator) {
    return _$updateLastReadLocatorAsyncAction.run(
      () => super.updateLastReadLocator(id, locator),
    );
  }

  late final _$refreshAllAsyncAction = AsyncAction(
    'BookstoreBase.refreshAll',
    context: context,
  );

  @override
  Future<void> refreshAll() {
    return _$refreshAllAsyncAction.run(() => super.refreshAll());
  }

  late final _$importFilesAsyncAction = AsyncAction(
    'BookstoreBase.importFiles',
    context: context,
  );

  @override
  Future<List<ImportOutcome>> importFiles(
    List<PlatformFile> files,
    ImportService service,
  ) {
    return _$importFilesAsyncAction.run(
      () => super.importFiles(files, service),
    );
  }

  late final _$BookstoreBaseActionController = ActionController(
    name: 'BookstoreBase',
    context: context,
  );

  @override
  Future<DbResult<List<Book>>> searchBooks(String query) {
    final _$actionInfo = _$BookstoreBaseActionController.startAction(
      name: 'BookstoreBase.searchBooks',
    );
    try {
      return super.searchBooks(query);
    } finally {
      _$BookstoreBaseActionController.endAction(_$actionInfo);
    }
  }

  @override
  String toString() {
    return '''
books: ${books},
favoriteBooks: ${favoriteBooks},
recentlyReadBooks: ${recentlyReadBooks},
isLoading: ${isLoading},
loadError: ${loadError},
isImporting: ${isImporting},
importTotal: ${importTotal},
importDone: ${importDone},
importCurrentFile: ${importCurrentFile},
importOutcomes: ${importOutcomes}
    ''';
  }
}
