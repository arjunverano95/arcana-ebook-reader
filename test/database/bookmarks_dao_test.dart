import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

BooksCompanion _book(String id) {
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
  );
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.insertBook(_book('book'));
    await db.insertBook(_book('other'));
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> add(
    ReadingPosition position, {
    String bookId = 'book',
    String title = 'mark',
    DateTime? createdAt,
  }) async {
    final result = await db.addBookmark(
      bookId: bookId,
      position: position,
      title: title,
      createdAt: createdAt ?? DateTime(2026, 12, 5),
    );
    return (result as DbOk<int>).value;
  }

  test('addBookmark stores the encoded position and returns the id', () async {
    const position = ReadingPosition.page(
      page: 7,
      pageCount: 90,
      totalProgression: 0.07,
    );

    final result = await db.addBookmark(
      bookId: 'book',
      position: position,
      title: 'Page 7',
      notes: 'a note',
      createdAt: DateTime(2026, 12, 5, 9),
    );

    expect(result, isA<DbOk<int>>());
    final bookmark = (await db.bookmarksFor('book')).single;
    expect(bookmark.id, (result as DbOk<int>).value);
    expect(bookmark.bookId, 'book');
    expect(bookmark.title, 'Page 7');
    expect(bookmark.notes, 'a note');
    expect(bookmark.locator, position.encode());
    expect(bookmark.pageNumber, 7);
    expect(bookmark.createdAt, DateTime(2026, 12, 5, 9));
  });

  test('bookmarksFor lists one book, newest first', () async {
    final oldest = await add(
      const ReadingPosition.epub(cfi: 'a'),
      createdAt: DateTime(2026, 12, 1),
    );
    final newest = await add(
      const ReadingPosition.epub(cfi: 'b'),
      createdAt: DateTime(2026, 12, 3),
    );
    final middle = await add(
      const ReadingPosition.epub(cfi: 'c'),
      createdAt: DateTime(2026, 12, 2),
    );
    await add(const ReadingPosition.epub(cfi: 'd'), bookId: 'other');

    expect((await db.bookmarksFor('book')).map((b) => b.id), [
      newest,
      middle,
      oldest,
    ]);
    expect(await db.bookmarksFor('nobody'), isEmpty);
  });

  test('removeBookmark deletes it, and a second remove is notFound', () async {
    final id = await add(const ReadingPosition.epub(cfi: 'a'));
    final kept = await add(const ReadingPosition.epub(cfi: 'b'));

    expect(await db.removeBookmark(id), isA<DbOk<void>>());
    expect((await db.bookmarksFor('book')).map((b) => b.id), [kept]);

    expect(
      await db.removeBookmark(id),
      isA<DbFailure<void>>().having(
        (f) => f.reason,
        'reason',
        DbFailureReason.notFound,
      ),
    );
  });

  group('bookmarkAt', () {
    test('finds an epub bookmark by place, whatever the total', () async {
      final id = await add(
        const ReadingPosition.epub(
          cfi: 'epubcfi(/6/4!/4/2)',
          href: 'ch1.xhtml',
          totalProgression: 0.10,
        ),
      );
      await add(const ReadingPosition.epub(cfi: 'epubcfi(/6/8)'));

      final hit = await db.bookmarkAt(
        'book',
        const ReadingPosition.epub(
          cfi: 'epubcfi(/6/4!/4/2)',
          href: 'ch1.xhtml',
          totalProgression: 0.1000001,
        ),
      );

      expect(hit?.id, id);
    });

    test('finds a page bookmark by page', () async {
      final id = await add(const ReadingPosition.page(page: 3, pageCount: 10));

      final hit = await db.bookmarkAt(
        'book',
        const ReadingPosition.page(
          page: 3,
          pageCount: 10,
          totalProgression: 0.3,
        ),
      );

      expect(hit?.id, id);
    });

    test('misses another place, another kind and another book', () async {
      await add(const ReadingPosition.epub(cfi: 'epubcfi(/6/4)'));
      await add(const ReadingPosition.page(page: 3, pageCount: 10));

      expect(
        await db.bookmarkAt(
          'book',
          const ReadingPosition.epub(cfi: 'epubcfi(/6/6)'),
        ),
        isNull,
      );
      expect(
        await db.bookmarkAt(
          'book',
          const ReadingPosition.page(page: 4, pageCount: 10),
        ),
        isNull,
      );
      expect(
        await db.bookmarkAt(
          'other',
          const ReadingPosition.epub(cfi: 'epubcfi(/6/4)'),
        ),
        isNull,
      );
    });

    test('skips a stored locator that does not decode', () async {
      await db
          .into(db.bookmarks)
          .insert(
            BookmarksCompanion.insert(
              bookId: 'book',
              title: 'legacy',
              locator: 'not json',
              createdAt: DateTime(2026, 12, 6),
            ),
          );
      final id = await add(const ReadingPosition.page(page: 2, pageCount: 5));

      final hit = await db.bookmarkAt(
        'book',
        const ReadingPosition.page(page: 2, pageCount: 5),
      );

      expect(hit?.id, id);
    });
  });
}
