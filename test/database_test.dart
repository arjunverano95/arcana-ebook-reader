import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

BooksCompanion _book({required String id, int isFavorite = 0}) {
  return BooksCompanion.insert(
    id: id,
    title: 'Title $id',
    author: 'Author',
    addedDate: DateTime(2026, 12, 4),
    isFavorite: isFavorite,
    filePath: '/books/$id.epub',
    fileType: 'epub',
    fileSize: 1024,
    lastReadLocator: '',
  );
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('inserted book is read back with getAllBooks', () async {
    expect(await db.insertBook(_book(id: 'book-1')), isA<DbOk<void>>());

    final books = await db.getAllBooks();

    expect(books, hasLength(1));
    expect(books.single.id, 'book-1');
    expect(books.single.title, 'Title book-1');
    expect(books.single.coverImageData, isNull);
  });

  test('getFavoriteBooks returns only books with isFavorite set', () async {
    await db.insertBook(_book(id: 'plain'));
    expect(await db.getFavoriteBooks(), isEmpty);

    await db.insertBook(_book(id: 'loved', isFavorite: 1));

    final favorites = await db.getFavoriteBooks();
    expect(favorites, hasLength(1));
    expect(favorites.single.id, 'loved');
  });
}
