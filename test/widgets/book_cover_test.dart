import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/widgets/book_cover.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_books.dart';

ImageProvider _imageOf(WidgetTester tester) {
  return tester.widget<Image>(find.byType(Image)).image;
}

/// Lets real image decoding finish, which FakeAsync can't.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  testWidgets(
    'a rebuild with fresh bytes keeps one provider and one cache entry',
    (WidgetTester tester) async {
      final List<int> png = await encodePng(tester);
      final ImageCache cache = PaintingBinding.instance.imageCache;

      await pumpBookApp(
        tester,
        BookCover(book: testBook(cover: png), width: 120),
      );
      final ImageProvider first = _imageOf(tester);
      await tester.runAsync(
        () => precacheImage(first, tester.element(find.byType(BookCover))),
      );
      await tester.pump();
      expect(cache.currentSize, 1);

      // The store re-reads a row on every change: a new Book, a new byte list.
      for (int i = 0; i < 2; i++) {
        final Book fresh = testBook(cover: List<int>.of(png));
        expect(identical(fresh.coverImageData, png), isFalse);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: BookCover(book: fresh, width: 120)),
          ),
        );
        expect(_imageOf(tester), first);
        expect(_imageOf(tester).hashCode, first.hashCode);
        await _settle(tester);
      }

      expect(cache.currentSize, 1);
      expect(find.byType(RawImage), findsOneWidget);
    },
  );

  testWidgets('a different cover is a different provider', (
    WidgetTester tester,
  ) async {
    final List<int> png = await encodePng(tester);
    await pumpBookApp(
      tester,
      BookCover(book: testBook(cover: png), width: 120),
    );
    final ImageProvider first = _imageOf(tester);

    for (final Book other in <Book>[
      testBook(id: 'book-2', cover: png),
      testBook(cover: png, contentHash: 'hash-2'),
      testBook(cover: <int>[...png, 0]),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BookCover(book: other, width: 120)),
        ),
      );
      expect(_imageOf(tester), isNot(first));
    }
  });

  testWidgets('the image is decoded at the cover width in device pixels', (
    WidgetTester tester,
  ) async {
    final List<int> png = await encodePng(tester);
    await pumpBookApp(
      tester,
      BookCover(book: testBook(cover: png), width: 133.4),
    );
    tester.view.devicePixelRatio = 2.0;
    await tester.pump();

    final ImageProvider image = _imageOf(tester);
    expect(image, isA<ResizeImage>());
    expect((image as ResizeImage).width, (133.4 * 2.0).round());
    expect(image.height, isNull);
  });

  testWidgets('the cover is 2:3 and covers its box', (
    WidgetTester tester,
  ) async {
    final List<int> png = await encodePng(tester);
    await pumpBookApp(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 120,
          child: BookCover(book: testBook(cover: png), width: 120),
        ),
      ),
    );

    final Size size = tester.getSize(find.byType(BookCover));
    expect(size.width, 120);
    expect(size.height, closeTo(180, 0.01));
    expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.cover);
  });

  testWidgets('a book with no cover shows its title on a placeholder', (
    WidgetTester tester,
  ) async {
    await pumpBookApp(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 120,
          child: BookCover(book: testBook(title: 'Dune'), width: 120),
        ),
      ),
    );

    expect(find.byType(Image), findsNothing);
    expect(find.text('Dune'), findsOneWidget);
    expect(tester.getSize(find.byType(BookCover)).height, closeTo(180, 0.01));
    final ThemeData theme = Theme.of(tester.element(find.byType(BookCover)));
    final ColoredBox surface = tester.widget(
      find.descendant(
        of: find.byType(BookCover),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(surface.color, theme.colorScheme.surfaceContainerHighest);
  });

  testWidgets('a cover that will not decode shows the placeholder', (
    WidgetTester tester,
  ) async {
    await pumpBookApp(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 120,
          child: BookCover(
            book: testBook(title: 'Dune', cover: <int>[1, 2, 3, 4]),
            width: 120,
          ),
        ),
      ),
    );
    await _settle(tester);
    await tester.pump();

    expect(find.text('Dune'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow cover at 2x text ends in an ellipsis, not overflow', (
    WidgetTester tester,
  ) async {
    await pumpBookApp(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 48,
          child: BookCover(
            book: testBook(title: 'A Very Long Book Title For A Small Cover'),
            width: 48,
          ),
        ),
      ),
      textScale: 2.0,
    );

    expect(tester.takeException(), isNull);
    final Text title = tester.widget<Text>(find.byType(Text));
    expect(title.overflow, TextOverflow.ellipsis);
    expect(title.maxLines, greaterThanOrEqualTo(1));
  });
}
