import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:flutter_test/flutter_test.dart';

Book _book({List<int> cover = const [1, 2, 3], String title = 'Title'}) {
  return Book(
    id: 'b1',
    title: title,
    author: 'Author',
    lastRead: DateTime(2026, 12, 4, 9),
    addedDate: DateTime(2026, 12, 1),
    isFavorite: 0,
    filePath: '/books/b1.epub',
    fileType: 'epub',
    fileSize: 1024,
    lastReadLocator: '',
    coverImageData: cover,
    totalPages: 300,
    currentPage: 12,
    progressPercent: 0.04,
    description: 'About',
    isbn: '123',
    publisher: 'Pub',
    publishDate: DateTime(2020),
    language: 'en',
    readingTime: 5,
    contentHash: 'abc',
    converterVersion: 1,
  );
}

void main() {
  group('==', () {
    test('is true for equal values, covers compared by content', () {
      final a = _book(cover: [1, 2, 3]);
      final b = _book(cover: List<int>.of([1, 2, 3]));

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('is false when only the cover content differs', () {
      expect(_book(cover: [1, 2, 3]), isNot(_book(cover: [1, 2, 4])));
    });

    test('is false when a field differs', () {
      expect(_book(), isNot(_book(title: 'Other')));
      expect(_book(), isNot(_book().copyWith(contentHash: () => 'xyz')));
      expect(_book(), isNot(_book().copyWith(converterVersion: () => 2)));
    });

    test('hashCode agrees with ==', () {
      final a = _book();
      final b = _book();
      expect({a, b}, hasLength(1));
      expect(_book().hashCode, isNot(_book(title: 'Other').hashCode));
    });
  });

  group('copyWith', () {
    test('with no arguments keeps everything', () {
      final book = _book();
      expect(book.copyWith(), book);
    });

    test('clears a nullable field with a function returning null', () {
      final cleared = _book().copyWith(lastRead: () => null);
      expect(cleared.lastRead, isNull);
      expect(cleared.title, 'Title');
    });

    test('clears every nullable field', () {
      final cleared = _book().copyWith(
        lastRead: () => null,
        totalPages: () => null,
        currentPage: () => null,
        progressPercent: () => null,
        description: () => null,
        isbn: () => null,
        publisher: () => null,
        publishDate: () => null,
        language: () => null,
        readingTime: () => null,
        contentHash: () => null,
        converterVersion: () => null,
      );
      expect(cleared.lastRead, isNull);
      expect(cleared.totalPages, isNull);
      expect(cleared.currentPage, isNull);
      expect(cleared.progressPercent, isNull);
      expect(cleared.description, isNull);
      expect(cleared.isbn, isNull);
      expect(cleared.publisher, isNull);
      expect(cleared.publishDate, isNull);
      expect(cleared.language, isNull);
      expect(cleared.readingTime, isNull);
      expect(cleared.contentHash, isNull);
      expect(cleared.converterVersion, isNull);
    });

    test('sets a nullable field to a value', () {
      expect(_book().copyWith(contentHash: () => 'x').contentHash, 'x');
    });

    test('replaces a non-null field', () {
      final changed = _book().copyWith(title: 'New', isFavorite: 1);
      expect(changed.title, 'New');
      expect(changed.isFavorite, 1);
    });
  });
}
