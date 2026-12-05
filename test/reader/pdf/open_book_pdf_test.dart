import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/open_book.dart';
import 'package:arcana_ebook_reader/reader/pdf/pdf_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _title = 'Dune';
const String _id = 'book-1';

const String _missing = "This book's file is missing.";
const String _unsupported = "Can't open this format yet.";

Book _book({String locator = ''}) {
  return Book(
    id: _id,
    title: _title,
    author: 'Frank Herbert',
    addedDate: DateTime(2026, 12, 5),
    isFavorite: 0,
    filePath: '/books/dune.pdf',
    fileType: 'pdf',
    fileSize: 1024,
    lastReadLocator: locator,
    coverImageData: const <int>[],
  );
}

/// The file check and the store actions, recorded. The file check is the only
/// seam the pdf path reaches before it would build a viewer, so a false
/// [exists] keeps the native renderer out of these tests.
class _Seams {
  _Seams({this.exists = false});

  bool exists;
  final List<String> checkedPaths = <String>[];
  final List<String> opened = <String>[];
  final List<String> removed = <String>[];

  bool fileExists(String path) {
    checkedPaths.add(path);
    return exists;
  }

  Future<DbResult<void>> markOpened(String id) async {
    opened.add(id);
    return const DbOk<void>(null);
  }

  Future<DbResult<void>> removeBook(String id) async {
    removed.add(id);
    return const DbOk<void>(null);
  }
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

/// Opens [book] with the app's own adapters, so [adapterFor] runs. Returns a
/// flag that turns true when [openBook] completes.
ValueNotifier<bool> _openBook(
  GlobalKey<NavigatorState> navigator,
  Book book,
  _Seams seams,
) {
  final ValueNotifier<bool> done = ValueNotifier<bool>(false);
  openBook(
    book,
    navigator: navigator.currentState,
    fileExists: seams.fileExists,
    markOpened: seams.markOpened,
    removeBook: seams.removeBook,
  ).then((_) => done.value = true);
  return done;
}

/// Unmounts everything, so no timer outlives the test.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  group('adapterFor for a pdf book', () {
    test('gives the PDF adapter, restoring the saved page', () {
      final ReadingPosition saved = ReadingPosition.page(
        page: 7,
        pageCount: 10,
        totalProgression: 0.7,
      );
      final ReaderAdapter? adapter = adapterFor(
        _book(locator: saved.encode()),
        ReadingPosition.decode(saved.encode()),
      );

      expect(adapter, isA<PdfReaderAdapter>());
      final PdfReaderAdapter pdf = adapter! as PdfReaderAdapter;
      expect(pdf.initialPageFor(10), 7);
      expect(pdf.initialPageFor(5), 5, reason: 'clamped to the page count');
      pdf.dispose();
    });

    test('with no saved position, opens at page 1', () {
      final ReaderAdapter? adapter = adapterFor(_book(), null);

      expect(adapter, isA<PdfReaderAdapter>());
      final PdfReaderAdapter pdf = adapter! as PdfReaderAdapter;
      expect(pdf.initialPageFor(10), 1);
      pdf.dispose();
    });
  });

  group('a pdf row', () {
    testWidgets('no longer gets "Can\'t open this format yet."', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams(exists: false);
      final ValueNotifier<bool> done = _openBook(navigator, _book(), seams);
      await tester.pumpAndSettle();

      expect(find.text(_title), findsOneWidget);
      expect(find.text(_missing), findsOneWidget);
      expect(find.text(_unsupported), findsNothing);
      expect(seams.checkedPaths, <String>['/books/dune.pdf']);
      expect(seams.opened, isEmpty);

      await tester.tap(find.widgetWithText(FilledButton, 'Back'));
      await tester.pumpAndSettle();

      expect(find.text('library'), findsOneWidget);
      expect(done.value, isTrue);

      await _unmount(tester);
    });
  });
}
