import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/open_book.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../shell/fake_reader_adapter.dart';

const String _title = 'Dune';
const String _id = 'book-1';

Book _book() {
  return Book(
    id: _id,
    title: _title,
    author: 'Frank Herbert',
    addedDate: DateTime(2026, 12, 5),
    isFavorite: 0,
    filePath: '/books/dune.pdf',
    fileType: 'pdf',
    fileSize: 1024,
    lastReadLocator: '',
    coverImageData: const <int>[],
  );
}

/// The library screen, with a navigator the tests open books on.
Future<GlobalKey<NavigatorState>> _library(WidgetTester tester) async {
  final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: const Scaffold(body: Text('library')),
    ),
  );
  return navigator;
}

/// Opens the book on [navigator] with a fake adapter that has no table of
/// contents. The database is never initialised, so every bookmark call fails
/// inside its guard. Returns the adapter, which the caller completes.
FakeReaderAdapter _openReader(GlobalKey<NavigatorState> navigator) {
  final List<FakeReaderAdapter> adapters = <FakeReaderAdapter>[];
  openBook(
    _book(),
    navigator: navigator.currentState,
    fileExists: (String _) => true,
    savePosition: (String id, ReadingPosition position) async =>
        const DbOk<void>(null),
    markOpened: (String id) async => const DbOk<void>(null),
    removeBook: (String id) async => const DbOk<void>(null),
    adapterFactory: (Book book, ReadingPosition? initial) {
      final FakeReaderAdapter adapter = FakeReaderAdapter();
      adapters.add(adapter);
      return adapter;
    },
  );
  return adapters.single;
}

/// Puts the reader's first page on screen, then shows the chrome with a
/// centre tap.
Future<void> _showChrome(WidgetTester tester, FakeReaderAdapter adapter) async {
  adapter.readyCompleter.complete();
  await tester.pumpAndSettle();
  adapter.emitProgress(
    ReaderProgress(
      position: ReadingPosition.page(page: 3, pageCount: 10),
      chapterTitle: 'Chapter 1',
    ),
  );
  await tester.pump();
  adapter.emitTap(0.5);
  await tester.pumpAndSettle();
}

/// Unmounts everything, so no timer outlives the test.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  group('the reader top bar', () {
    testWidgets('shows the Contents button and the bookmark button', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final FakeReaderAdapter adapter = _openReader(navigator);
      await _showChrome(tester, adapter);

      expect(find.byTooltip('Contents and bookmarks'), findsOneWidget);
      expect(find.byTooltip('Add bookmark'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _unmount(tester);
    });

    testWidgets('the Contents button opens the sheet with only Bookmarks when '
        'the book has no table of contents', (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final FakeReaderAdapter adapter = _openReader(navigator);
      await _showChrome(tester, adapter);

      await tester.tap(find.byTooltip('Contents and bookmarks'));
      await tester.pumpAndSettle();

      expect(find.text('Bookmarks'), findsOneWidget);
      expect(find.text('Contents'), findsNothing);
      expect(find.byType(TabBar), findsNothing);
      expect(tester.takeException(), isNull);

      await _unmount(tester);
    });

    testWidgets('popping the reader route after the store is disposed throws '
        'nothing', (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final FakeReaderAdapter adapter = _openReader(navigator);
      await _showChrome(tester, adapter);

      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.text('library'), findsOneWidget);
      expect(adapter.disposed, isTrue);
      expect(tester.takeException(), isNull);

      await _unmount(tester);
    });
  });
}
