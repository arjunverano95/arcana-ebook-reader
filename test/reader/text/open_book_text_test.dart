import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/open_book.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/text/converted_reader_adapter.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _title = 'Pushkin';
const String _id = 'book-1';

const String _missing = "This book's file is missing.";
const String _unsupported = "Can't open this format yet.";

/// The converted formats, by `Books.fileType`.
const Map<String, BookFormat> _converted = <String, BookFormat>{
  'txt': BookFormat.txt,
  'kf8': BookFormat.kf8,
  'mobi7': BookFormat.mobi7,
  'palmDoc': BookFormat.palmDoc,
  'fb2': BookFormat.fb2,
  'fb2Zip': BookFormat.fb2Zip,
};

Book _book({String fileType = 'txt'}) {
  return Book(
    id: _id,
    title: _title,
    author: 'Alexander Pushkin',
    addedDate: DateTime(2026, 12, 5),
    isFavorite: 0,
    filePath: '/books/pushkin.$fileType',
    fileType: fileType,
    fileSize: 1024,
    lastReadLocator: '',
    coverImageData: const <int>[],
    contentHash: 'abc123',
    converterVersion: 1,
  );
}

/// The adapter [adapterFor] gives a converted book of [fileType].
ConvertedReaderAdapter _adapterFor(
  String fileType, {
  ReadingPosition? initial,
}) {
  final ReaderAdapter? adapter = adapterFor(_book(fileType: fileType), initial);
  return adapter! as ConvertedReaderAdapter;
}

/// The file check and the store actions, recorded. The file check is the only
/// seam the converted path reaches before it would build a viewer, so a false
/// [exists] keeps the EPUB reader out of these tests.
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
  group('adapterFor for a converted book', () {
    for (final MapEntry<String, BookFormat> entry in _converted.entries) {
      test(
        '${entry.key} gives the converted adapter for ${entry.value.name}',
        () {
          final Book book = _book(fileType: entry.key);
          final ReaderAdapter? adapter = adapterFor(book, null);

          expect(adapter, isA<ConvertedReaderAdapter>());
          final ConvertedReaderAdapter converted =
              adapter! as ConvertedReaderAdapter;
          expect(converted.format, entry.value);
          expect(converted.source.path, book.filePath);
          expect(converted.contentHash, 'abc123');
          expect(converted.converterVersion, 1);
          converted.dispose();
        },
      );
    }

    test('passes the saved position on as initial', () {
      const ReadingPosition saved = ReadingPosition.epub(
        cfi: 'epubcfi(/6/4)',
        totalProgression: 0.3,
      );
      final ConvertedReaderAdapter adapter = _adapterFor('txt', initial: saved);

      expect(adapter.initial, saved);
      adapter.dispose();
    });

    test('with no saved position, has no initial position', () {
      final ConvertedReaderAdapter adapter = _adapterFor('txt');

      expect(adapter.initial, isNull);
      adapter.dispose();
    });
  });

  group('the Text encoding action', () {
    test('TXT and PalmDOC get Text encoding, the others none', () {
      for (final String type in <String>['txt', 'palmDoc']) {
        final ConvertedReaderAdapter adapter = _adapterFor(type);
        expect(
          adapter.extraActions.map((ReaderAction action) => action.label),
          <String>['Text encoding'],
          reason: type,
        );
        adapter.dispose();
      }
      for (final String type in <String>['kf8', 'mobi7', 'fb2', 'fb2Zip']) {
        final ConvertedReaderAdapter adapter = _adapterFor(type);
        expect(adapter.extraActions, isEmpty, reason: type);
        adapter.dispose();
      }
    });
  });

  group('a converted row', () {
    for (final String type in <String>['txt', 'fb2Zip']) {
      testWidgets('$type: "This book\'s file is missing.", not "Can\'t open '
          'this format yet."', (WidgetTester tester) async {
        final GlobalKey<NavigatorState> navigator = await _library(tester);
        final _Seams seams = _Seams(exists: false);
        final Book book = _book(fileType: type);
        final ValueNotifier<bool> done = _openBook(navigator, book, seams);
        await tester.pumpAndSettle();

        expect(find.text(_title), findsOneWidget);
        expect(find.text(_missing), findsOneWidget);
        expect(find.text(_unsupported), findsNothing);
        expect(seams.checkedPaths, <String>[book.filePath]);
        expect(seams.opened, isEmpty);

        await tester.tap(find.widgetWithText(FilledButton, 'Back'));
        await tester.pumpAndSettle();

        expect(find.text('library'), findsOneWidget);
        expect(done.value, isTrue);

        await _unmount(tester);
      });
    }
  });
}
