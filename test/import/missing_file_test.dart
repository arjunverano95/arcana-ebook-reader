import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/widgets/ebookReader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Book _missingBook() {
  return Book(
    id: 'book-1',
    title: 'Title',
    author: 'Author',
    addedDate: DateTime(2026, 12, 4),
    isFavorite: 0,
    filePath: '/does/not/exist/book-1.epub',
    fileType: 'epub',
    fileSize: 1024,
    lastReadLocator: '',
    coverImageData: const [],
  );
}

void main() {
  testWidgets('missing file shows a SnackBar and deletes only on Remove', (
    tester,
  ) async {
    late BuildContext captured;
    final deleted = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              captured = ctx;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    final book = _missingBook();
    showMissingBookFile(
      captured,
      book,
      deleteBook: (id) async {
        deleted.add(id);
        return true;
      },
      refreshLibrary: () async {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));

    expect(find.text("This book's file is missing"), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    expect(deleted, isEmpty);

    await tester.tap(find.text('Remove'));
    await tester.pump();

    expect(deleted, [book.id]);
  });
}
