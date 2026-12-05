import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmarks_tab.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const String _bookId = 'book';

const ReadingPosition _epub = ReadingPosition.epub(
  cfi: 'cfi-1',
  href: 'ch1.html',
  progression: 0.1,
  totalProgression: 0.42,
);

const ReadingPosition _otherEpub = ReadingPosition.epub(
  cfi: 'cfi-2',
  href: 'ch2.html',
  progression: 0.5,
  totalProgression: 0.6,
);

const ReadingPosition _page = ReadingPosition.page(
  page: 3,
  pageCount: 10,
  totalProgression: 0.3,
);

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

Bookmark _bookmark({
  String title = '',
  ReadingPosition position = _epub,
  DateTime? createdAt,
}) {
  return Bookmark(
    id: 1,
    bookId: _bookId,
    title: title,
    locator: position.encode(),
    createdAt: createdAt ?? DateTime(2026, 12, 5),
  );
}

void main() {
  group('DatabaseBookmarkStore', () {
    late AppDatabase db;
    late DatabaseBookmarkStore store;
    late int notifications;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.insertBook(_book(_bookId));
      store = DatabaseBookmarkStore(bookId: _bookId, database: () => db);
      notifications = 0;
      store.addListener(() => notifications++);
    });

    tearDown(() async {
      store.dispose();
      await db.close();
    });

    test('add then list gives the bookmark, newest first', () async {
      final DbResult<int> first = await store.add(_epub, title: 'One');
      await Future<void>.delayed(const Duration(milliseconds: 2));
      final DbResult<int> second = await store.add(_page, title: '');

      expect(first, isA<DbOk<int>>());
      expect(second, isA<DbOk<int>>());
      final DbResult<List<Bookmark>> listed = await store.list();
      final List<Bookmark> bookmarks = (listed as DbOk<List<Bookmark>>).value;
      expect(bookmarks.map((Bookmark b) => b.title), <String>['', 'One']);
      expect(bookmarks.last.id, (first as DbOk<int>).value);
      expect(bookmarks.last.bookId, _bookId);
    });

    test('at finds a bookmark by place, and gives null elsewhere', () async {
      await store.add(_epub, title: 'One');

      final DbResult<Bookmark?> found = await store.at(_epub);
      final DbResult<Bookmark?> elsewhere = await store.at(_otherEpub);

      expect((found as DbOk<Bookmark?>).value?.title, 'One');
      expect((elsewhere as DbOk<Bookmark?>).value, isNull);
    });

    test('remove deletes the bookmark', () async {
      final int id =
          ((await store.add(_epub, title: 'One')) as DbOk<int>).value;

      final DbResult<void> removed = await store.remove(id);

      expect(removed, isA<DbOk<void>>());
      final DbResult<List<Bookmark>> listed = await store.list();
      expect((listed as DbOk<List<Bookmark>>).value, isEmpty);
    });

    test('notifies after a successful add and remove', () async {
      final int id =
          ((await store.add(_epub, title: 'One')) as DbOk<int>).value;
      expect(notifications, 1);

      await store.remove(id);
      expect(notifications, 2);
    });

    test('reads do not notify', () async {
      await store.list();
      await store.at(_epub);
      expect(notifications, 0);
    });

    test('a failed add does not notify', () async {
      final DatabaseBookmarkStore unknown = DatabaseBookmarkStore(
        bookId: 'no-such-book',
        database: () => db,
      );
      var unknownNotifications = 0;
      unknown.addListener(() => unknownNotifications++);

      final DbResult<int> result = await unknown.add(_epub, title: 'One');

      expect(result, isA<DbFailure<int>>());
      expect((result as DbFailure<int>).reason, DbFailureReason.constraint);
      expect(unknownNotifications, 0);
      unknown.dispose();
    });

    test('a failed remove does not notify', () async {
      final DbResult<void> result = await store.remove(999);

      expect(result, isA<DbFailure<void>>());
      expect(notifications, 0);
    });

    test('a write finishing after dispose does not throw', () async {
      final DatabaseBookmarkStore disposed = DatabaseBookmarkStore(
        bookId: _bookId,
        database: () => db,
      );
      final Future<DbResult<int>> pending = disposed.add(_epub, title: 'One');
      disposed.dispose();

      expect(await pending, isA<DbOk<int>>());
    });
  });

  group('DatabaseBookmarkStore without a database', () {
    // DatabaseService.database is `_database!`: it throws until initialised.
    final DatabaseBookmarkStore store = DatabaseBookmarkStore(
      bookId: _bookId,
      database: () => throw StateError('not initialised'),
    );

    test('every call gives a failure and never throws', () async {
      expect(await store.list(), isA<DbFailure<List<Bookmark>>>());
      expect(await store.at(_epub), isA<DbFailure<Bookmark?>>());
      expect(await store.add(_epub, title: 'One'), isA<DbFailure<int>>());
      expect(await store.remove(1), isA<DbFailure<void>>());
    });

    test('the default database is not read until a call', () async {
      final DatabaseBookmarkStore byDefault = DatabaseBookmarkStore(
        bookId: _bookId,
      );

      expect(await byDefault.list(), isA<DbFailure<List<Bookmark>>>());
    });
  });

  group('bookmarkTitleFor', () {
    test('is the trimmed chapter title', () {
      const ReaderProgress progress = ReaderProgress(
        position: _epub,
        chapterTitle: '  Chapter 2 ',
      );
      expect(bookmarkTitleFor(progress), 'Chapter 2');
    });

    test('is empty for a blank, a missing title and no progress', () {
      expect(
        bookmarkTitleFor(
          const ReaderProgress(position: _epub, chapterTitle: '   '),
        ),
        '',
      );
      expect(bookmarkTitleFor(const ReaderProgress(position: _epub)), '');
      expect(bookmarkTitleFor(null), '');
    });
  });

  group('bookmarkHeading', () {
    test('is the title', () {
      expect(bookmarkHeading(_bookmark(title: 'Chapter 2')), 'Chapter 2');
    });

    test('is the page for a page position without a title', () {
      expect(bookmarkHeading(_bookmark(position: _page)), 'Page 3 of 10');
    });

    test('keeps a page position title', () {
      expect(
        bookmarkHeading(_bookmark(title: 'Prologue', position: _page)),
        'Prologue',
      );
    });

    test('falls back to Bookmark when there is nothing else', () {
      expect(bookmarkHeading(_bookmark()), 'Bookmark');
    });
  });

  group('bookmarkDetails', () {
    test('an EPUB shows the percentage and the date', () {
      expect(
        bookmarkDetails(_bookmark(title: 'Chapter 2')),
        '42% · 5 Dec 2026',
      );
    });

    test('a page bookmark whose heading is the page does not repeat it', () {
      expect(bookmarkDetails(_bookmark(position: _page)), '30% · 5 Dec 2026');
    });

    test('a page bookmark with a chapter title shows the page', () {
      expect(
        bookmarkDetails(_bookmark(title: 'Prologue', position: _page)),
        'Page 3 of 10 · 30% · 5 Dec 2026',
      );
    });

    test('leaves out the percentage when there is none', () {
      const ReadingPosition noTotal = ReadingPosition.epub(cfi: 'cfi-1');
      expect(
        bookmarkDetails(_bookmark(title: 'One', position: noTotal)),
        '5 Dec 2026',
      );
    });

    test('rounds the percentage', () {
      const ReadingPosition position = ReadingPosition.epub(
        cfi: 'cfi-1',
        totalProgression: 0.456,
      );
      expect(
        bookmarkDetails(_bookmark(title: 'One', position: position)),
        '46% · 5 Dec 2026',
      );
    });

    test('shows only the date when the locator does not decode', () {
      final Bookmark broken = Bookmark(
        id: 1,
        bookId: _bookId,
        title: 'One',
        locator: 'not a locator',
        createdAt: DateTime(2026, 12, 5),
      );
      expect(bookmarkDetails(broken), '5 Dec 2026');
    });
  });

  group('formatBookmarkDate', () {
    test('is day, short month, year', () {
      expect(formatBookmarkDate(DateTime(2026, 12, 5)), '5 Dec 2026');
      expect(formatBookmarkDate(DateTime(2027, 1, 31)), '31 Jan 2027');
    });

    test('names every month', () {
      final List<String> names = <String>[
        for (var month = 1; month <= 12; month++)
          formatBookmarkDate(DateTime(2026, month, 1)).split(' ')[1],
      ];
      expect(names, <String>[
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ]);
    });
  });
}
