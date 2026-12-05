import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/epub/epub_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/open_book.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_reader_adapter.dart';

const String _title = 'Dune';
const String _id = 'book-1';
const Key _renderer = Key('fake-renderer');

const String _missing = "This book's file is missing.";
const String _unsupported = "Can't open this format yet.";
const String _unreadable = "This book couldn't be opened.";

Book _book({String fileType = 'epub', String locator = ''}) {
  return Book(
    id: _id,
    title: _title,
    author: 'Frank Herbert',
    addedDate: DateTime(2026, 12, 5),
    isFavorite: 0,
    filePath: '/books/dune.$fileType',
    fileType: fileType,
    fileSize: 1024,
    lastReadLocator: locator,
    coverImageData: const <int>[],
  );
}

ReaderProgress _at(int n) {
  return ReaderProgress(
    position: ReadingPosition.epub(
      cfi: 'cfi-$n',
      href: 'ch1.html',
      progression: 0.1,
      totalProgression: n / 100,
    ),
  );
}

/// The store actions, the file check and the adapters, recorded.
class _Seams {
  _Seams({this.exists = true});

  bool exists;
  DbResult<void> markResult = const DbOk<void>(null);
  DbResult<void> removeResult = const DbOk<void>(null);
  DbResult<void> saveResult = const DbOk<void>(null);

  final List<String> checkedPaths = <String>[];
  final List<String> opened = <String>[];
  final List<String> removed = <String>[];
  final List<(String, ReadingPosition)> saved = <(String, ReadingPosition)>[];
  final List<ReadingPosition?> initials = <ReadingPosition?>[];
  final List<FakeReaderAdapter> adapters = <FakeReaderAdapter>[];

  FakeReaderAdapter get adapter => adapters.last;

  bool fileExists(String path) {
    checkedPaths.add(path);
    return exists;
  }

  Future<DbResult<void>> markOpened(String id) async {
    opened.add(id);
    return markResult;
  }

  Future<DbResult<void>> removeBook(String id) async {
    removed.add(id);
    return removeResult;
  }

  Future<DbResult<void>> savePosition(String id, ReadingPosition p) async {
    saved.add((id, p));
    return saveResult;
  }

  ReaderAdapter? fakeAdapter(Book book, ReadingPosition? initial) {
    initials.add(initial);
    final FakeReaderAdapter adapter = FakeReaderAdapter();
    adapters.add(adapter);
    return adapter;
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

/// Opens [book] with [seams]. [defaultAdapters] uses [adapterFor] instead of
/// the fake. Returns a flag that turns true when [openBook] completes.
ValueNotifier<bool> _openBook(
  GlobalKey<NavigatorState> navigator,
  Book book,
  _Seams seams, {
  bool defaultAdapters = false,
}) {
  final ValueNotifier<bool> done = ValueNotifier<bool>(false);
  openBook(
    book,
    navigator: navigator.currentState,
    fileExists: seams.fileExists,
    savePosition: seams.savePosition,
    markOpened: seams.markOpened,
    removeBook: seams.removeBook,
    adapterFactory: defaultAdapters ? null : seams.fakeAdapter,
  ).then((_) => done.value = true);
  return done;
}

/// Opens [book] in the reader and puts its first page on screen.
Future<ValueNotifier<bool>> _openReader(
  WidgetTester tester,
  GlobalKey<NavigatorState> navigator,
  Book book,
  _Seams seams,
) async {
  final ValueNotifier<bool> done = _openBook(navigator, book, seams);
  await tester.pump();
  seams.adapter.readyCompleter.complete();
  await tester.pumpAndSettle();
  return done;
}

Future<void> _confirmRemove(WidgetTester tester) async {
  await tester.tap(find.text('Remove from library'));
  await tester.pumpAndSettle();
  expect(find.text('Remove "$_title"?'), findsOneWidget);
  await tester.tap(find.widgetWithText(TextButton, 'Remove'));
  await tester.pumpAndSettle();
}

/// Unmounts everything, so no timer outlives the test.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  group('adapterFor', () {
    test('gives the EPUB adapter for an epub, at the saved position', () {
      const ReadingPosition saved = ReadingPosition.epub(cfi: 'epubcfi(/6/4)');
      final ReaderAdapter? adapter = adapterFor(_book(), saved);

      expect(adapter, isA<EpubReaderAdapter>());
      expect((adapter! as EpubReaderAdapter).initialTarget, 'epubcfi(/6/4)');
      adapter.dispose();
    });

    test('gives nothing for any other type, known or not', () {
      for (final String type in <String>['docx', 'EPUB', '']) {
        expect(adapterFor(_book(fileType: type), null), isNull, reason: type);
      }
    });
  });

  group('the reader path', () {
    testWidgets('opens the reader, marks the book opened once, and hands the '
        'adapter the saved position', (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams();
      const ReadingPosition saved = ReadingPosition.epub(
        cfi: 'epubcfi(/6/4)',
        href: 'ch2.html',
        progression: 0.5,
        totalProgression: 0.3,
      );

      final ValueNotifier<bool> done = await _openReader(
        tester,
        navigator,
        _book(locator: saved.encode()),
        seams,
      );

      expect(find.byKey(_renderer), findsOneWidget);
      expect(seams.checkedPaths, <String>['/books/dune.epub']);
      expect(seams.opened, <String>[_id]);
      expect(seams.initials, <ReadingPosition?>[saved]);
      expect(find.byType(SnackBar), findsNothing);
      expect(done.value, isFalse);

      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.text('library'), findsOneWidget);
      expect(done.value, isTrue);
      expect(seams.opened, hasLength(1));
      expect(seams.adapter.disposed, isTrue);

      await _unmount(tester);
    });

    testWidgets('an old {progress} row opens at the start', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams();

      await _openReader(
        tester,
        navigator,
        _book(locator: '{"progress":0.4}'),
        seams,
      );

      expect(seams.initials, <ReadingPosition?>[null]);

      await _unmount(tester);
    });

    testWidgets('a failure to mark the book opened is reported, and the book '
        'still opens', (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams()
        ..markResult = const DbFailure<void>(DbFailureReason.unavailable);

      await _openReader(tester, navigator, _book(), seams);

      expect(tester.takeException(), isA<DbFailure<void>>());
      expect(find.byKey(_renderer), findsOneWidget);

      await _unmount(tester);
    });

    testWidgets('AC4: 10 positions within 500 ms give 1 save, and a pop '
        'saves the pending one', (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams();
      await _openReader(tester, navigator, _book(), seams);

      for (int i = 1; i <= 10; i++) {
        seams.adapter.emitProgress(_at(i));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(seconds: 2));

      expect(seams.saved, <(String, ReadingPosition)>[(_id, _at(10).position)]);

      seams.adapter.emitProgress(_at(11));
      await tester.pump(const Duration(milliseconds: 100));
      expect(seams.saved, hasLength(1));

      navigator.currentState!.pop();
      await tester.pump(const Duration(milliseconds: 10));

      expect(seams.saved.last, (_id, _at(11).position));

      await tester.pumpAndSettle();
      expect(seams.saved, hasLength(2));

      await _unmount(tester);
    });

    testWidgets('a save that fails is reported', (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams()
        ..saveResult = const DbFailure<void>(DbFailureReason.unavailable);
      await _openReader(tester, navigator, _book(), seams);

      seams.adapter.emitProgress(_at(1));
      await tester.pump(const Duration(seconds: 2));

      expect(seams.saved, hasLength(1));
      expect(
        tester.takeException().toString(),
        contains('The reading position was not saved'),
      );

      await _unmount(tester);
    });

    testWidgets('a load error shows the error view, whose Remove removes the '
        'book and closes the reader', (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams();
      final ValueNotifier<bool> done = await _openReader(
        tester,
        navigator,
        _book(),
        seams,
      );

      seams.adapter.emitLoadError();
      await tester.pumpAndSettle();

      expect(find.text(_unreadable), findsOneWidget);
      expect(find.text(_title), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      await _confirmRemove(tester);

      expect(seams.removed, <String>[_id]);
      expect(find.text('library'), findsOneWidget);
      expect(done.value, isTrue);

      await _unmount(tester);
    });
  });

  group('E4: a missing file', () {
    testWidgets('shows the title and a plain line, and marks nothing opened', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams(exists: false);

      _openBook(navigator, _book(), seams);
      await tester.pumpAndSettle();

      expect(find.text(_title), findsOneWidget);
      expect(find.text(_missing), findsOneWidget);
      expect(find.text('Remove from library'), findsOneWidget);
      expect(find.byKey(_renderer), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(seams.opened, isEmpty);
      expect(seams.adapter.disposed, isTrue, reason: 'the reader never opens');

      await _unmount(tester);
    });

    testWidgets('Remove, confirmed, removes the book once and goes back', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams(exists: false);
      final ValueNotifier<bool> done = _openBook(navigator, _book(), seams);
      await tester.pumpAndSettle();

      await _confirmRemove(tester);

      expect(seams.removed, <String>[_id]);
      expect(find.text(_missing), findsNothing);
      expect(find.text('library'), findsOneWidget);
      expect(done.value, isTrue);
      expect(seams.opened, isEmpty);

      await _unmount(tester);
    });

    testWidgets('Cancel removes nothing, and Back goes back', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams(exists: false);
      final ValueNotifier<bool> done = _openBook(navigator, _book(), seams);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Remove from library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(seams.removed, isEmpty);
      expect(find.text(_missing), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Back'));
      await tester.pumpAndSettle();

      expect(find.text('library'), findsOneWidget);
      expect(done.value, isTrue);

      await _unmount(tester);
    });

    testWidgets(
      "Remove of a book that's already gone (notFound) closes the error view "
      'and reports nothing',
      (WidgetTester tester) async {
        final GlobalKey<NavigatorState> navigator = await _library(tester);
        final _Seams seams = _Seams(exists: false)
          ..removeResult = const DbFailure<void>(DbFailureReason.notFound);
        final ValueNotifier<bool> done = _openBook(navigator, _book(), seams);
        await tester.pumpAndSettle();

        await _confirmRemove(tester);

        expect(seams.removed, <String>[_id]);
        expect(tester.takeException(), isNull);
        expect(find.text(_missing), findsNothing);
        expect(find.text('library'), findsOneWidget);
        expect(done.value, isTrue);

        await _unmount(tester);
      },
    );

    testWidgets('a failed remove is reported, and the error view stays', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);
      final _Seams seams = _Seams(exists: false)
        ..removeResult = const DbFailure<void>(DbFailureReason.unknown);
      _openBook(navigator, _book(), seams);
      await tester.pumpAndSettle();

      await _confirmRemove(tester);

      expect(seams.removed, <String>[_id]);
      expect(tester.takeException(), isA<DbFailure<void>>());
      expect(find.text(_missing), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      await _unmount(tester);
    });
  });

  group('a type with no reader', () {
    for (final String type in <String>['docx']) {
      testWidgets('$type: "Can\'t open this format yet.", and Back goes back', (
        WidgetTester tester,
      ) async {
        final GlobalKey<NavigatorState> navigator = await _library(tester);
        final _Seams seams = _Seams(exists: false);
        final ValueNotifier<bool> done = _openBook(
          navigator,
          _book(fileType: type),
          seams,
          defaultAdapters: true,
        );
        await tester.pumpAndSettle();

        expect(find.text(_title), findsOneWidget);
        expect(find.text(_unsupported), findsOneWidget);
        expect(
          find.text(_missing),
          findsNothing,
          reason: 'the type comes first',
        );
        expect(seams.checkedPaths, isEmpty);
        expect(seams.opened, isEmpty);
        expect(find.byType(SnackBar), findsNothing);

        await tester.tap(find.widgetWithText(FilledButton, 'Back'));
        await tester.pumpAndSettle();

        expect(find.text('library'), findsOneWidget);
        expect(done.value, isTrue);

        await _unmount(tester);
      });
    }
  });

  group('D26: nothing outlives its error', () {
    testWidgets('after Back from an error, the next book opens with no trace '
        'of it', (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = await _library(tester);

      _openBook(navigator, _book(), _Seams(exists: false));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Back'));
      await tester.pumpAndSettle();

      _openBook(
        navigator,
        _book(fileType: 'docx'),
        _Seams(),
        defaultAdapters: true,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Back'));
      await tester.pumpAndSettle();

      final _Seams seams = _Seams();
      await _openReader(tester, navigator, _book(), seams);

      expect(find.byKey(_renderer), findsOneWidget);
      expect(find.text(_missing), findsNothing);
      expect(find.text(_unsupported), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(seams.opened, <String>[_id]);

      await _unmount(tester);
    });
  });
}
