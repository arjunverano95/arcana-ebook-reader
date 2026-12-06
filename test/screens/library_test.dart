import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/database/database.dart' as db;
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/open_book.dart';
import 'package:arcana_ebook_reader/screens/library.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/book_card.dart';
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobx/mobx.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../reader/shell/fake_reader_adapter.dart';
import '../theme/contrast.dart';
import '../widgets/test_books.dart';
import 'fake_bookstore.dart';

/// Records what the Library asked for.
class _Spy {
  final List<Book> opened = <Book>[];
  int imports = 0;

  Future<void> open(Book book) async => opened.add(book);

  Future<void> import() async => imports++;
}

/// The pieces of one Library under test.
class _Rig {
  _Rig(this.store, this.prefs, this.spy);

  final FakeBookstore store;
  final AppPrefs prefs;
  final _Spy spy;
}

Future<AppPrefs> _loadPrefs(WidgetTester tester) async {
  final AppPrefs? prefs = await tester.runAsync(AppPrefs.load);
  return prefs!;
}

/// Pumps a Library over [books] on a 360 x 800 dp screen, the size the app is
/// locked to. Passing [prefs] reopens the screen on saved choices, as a
/// restart would.
Future<_Rig> _open(
  WidgetTester tester, {
  List<Book> books = const <Book>[],
  bool loading = false,
  AppPrefs? prefs,
  FakeBookstore? store,
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
  String? query,
  LibraryFilter filter = LibraryFilter.all,
}) async {
  final FakeBookstore fake = store ?? FakeBookstore();
  if (store == null) fake.seed(books, loading: loading);
  final AppPrefs saved = prefs ?? await _loadPrefs(tester);
  final _Spy spy = _Spy();

  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: brightness == Brightness.light
          ? ThemeMode.light
          : ThemeMode.dark,
      builder: (BuildContext context, Widget? child) {
        return MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
      },
      home: Library(
        // A new key, so a second pump builds a new screen, not an update.
        key: UniqueKey(),
        initialFilter: filter,
        store: fake,
        prefs: saved,
        openBook: spy.open,
        importBooks: spy.import,
      ),
    ),
  );
  await tester.pump();
  if (query != null) {
    await tester.enterText(find.byType(EditableText), query);
    await tester.pump();
  }
  return _Rig(fake, saved, spy);
}

List<String> _titles(WidgetTester tester) {
  return tester
      .widgetList<BookCard>(find.byType(BookCard))
      .map((BookCard card) => card.book.title)
      .toList();
}

Book _book(
  String id,
  String title, {
  String author = 'Frank Herbert',
  int favorite = 0,
  int added = 1,
  int? read,
}) {
  return testBook(
    id: id,
    title: title,
    author: author,
    favorite: favorite,
  ).copyWith(
    addedDate: DateTime(2026, 12, added),
    lastRead: () => read == null ? null : DateTime(2026, 12, read),
  );
}

/// Three books that put each sort in a different order. The titles differ in
/// case, one author is lower case, and one author is missing.
List<Book> _sortBooks() {
  return <Book>[
    _book('a', 'apple', author: 'Zed', added: 1, read: 2),
    _book('b', 'Banana', author: 'mia', added: 3, read: 3),
    _book('c', 'cherry', author: 'Unknown Author', added: 2),
  ];
}

Rect _rect(WidgetTester tester, Finder finder) => tester.getRect(finder);

Future<void> _scrollToEnd(WidgetTester tester) async {
  for (int i = 0; i < 4; i++) {
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
  }
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('view (R4)', () {
    testWidgets('opens as a grid of two columns with fresh prefs', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        books: <Book>[
          _book('a', 'One'),
          _book('b', 'Two'),
          _book('c', 'Three'),
        ],
      );

      final List<BookCard> cards = tester
          .widgetList<BookCard>(find.byType(BookCard))
          .toList();
      expect(cards, hasLength(3));
      expect(
        cards.every((BookCard card) => card.layout == BookCardLayout.grid),
        isTrue,
      );
      final Finder card = find.byType(BookCard);
      expect(
        tester.getTopLeft(card.at(0)).dy,
        tester.getTopLeft(card.at(1)).dy,
      );
      expect(
        tester.getTopLeft(card.at(0)).dx,
        tester.getTopLeft(card.at(2)).dx,
      );
      expect(find.byTooltip('Book actions'), findsNothing);
    });

    testWidgets('switching to List shows list cards and survives a restart', (
      WidgetTester tester,
    ) async {
      final List<Book> books = <Book>[_book('a', 'One'), _book('b', 'Two')];
      await _open(tester, books: books);

      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widgetList<BookCard>(find.byType(BookCard))
            .every((BookCard card) => card.layout == BookCardLayout.list),
        isTrue,
      );
      expect(find.byTooltip('Book actions'), findsNWidgets(2));

      // A restart: preferences read again from storage, a new screen.
      final AppPrefs fresh = await _loadPrefs(tester);
      expect(fresh.libraryView, LibraryView.list);
      await _open(tester, books: books, prefs: fresh);

      expect(
        tester
            .widgetList<BookCard>(find.byType(BookCard))
            .every((BookCard card) => card.layout == BookCardLayout.list),
        isTrue,
      );

      await tester.tap(find.byTooltip('Grid'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<BookCard>(find.byType(BookCard))
            .every((BookCard card) => card.layout == BookCardLayout.grid),
        isTrue,
      );
      expect((await _loadPrefs(tester)).libraryView, LibraryView.grid);
    });
  });

  group('sort (R5)', () {
    const Map<LibrarySort, (String, List<String>)> cases =
        <LibrarySort, (String, List<String>)>{
          LibrarySort.titleAsc: (
            'Title A–Z',
            <String>['apple', 'Banana', 'cherry'],
          ),
          LibrarySort.titleDesc: (
            'Title Z–A',
            <String>['cherry', 'Banana', 'apple'],
          ),
          LibrarySort.recentlyAdded: (
            'Recently added',
            <String>['Banana', 'cherry', 'apple'],
          ),
          // cherry was never read, so it goes last.
          LibrarySort.recentlyRead: (
            'Recently read',
            <String>['Banana', 'apple', 'cherry'],
          ),
          // cherry has no author, so it goes last although "unknown author"
          // sorts before "zed".
          LibrarySort.author: ('Author', <String>['Banana', 'apple', 'cherry']),
        };

    for (final MapEntry<LibrarySort, (String, List<String>)> entry
        in cases.entries) {
      testWidgets('${entry.key.name} orders the books and is saved', (
        WidgetTester tester,
      ) async {
        final (String label, List<String> order) = entry.value;
        await _open(tester, books: _sortBooks());

        await tester.tap(find.byTooltip('Sort'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();

        expect(_titles(tester), order);

        // Saved: a fresh load reads it, and a new screen opens in that order.
        final AppPrefs fresh = await _loadPrefs(tester);
        expect(fresh.librarySort, entry.key);
        await _open(tester, books: _sortBooks(), prefs: fresh);
        expect(_titles(tester), order);
      });
    }

    testWidgets('the menu lists the five orders and checks the current one', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _sortBooks());

      await tester.tap(find.byTooltip('Sort'));
      await tester.pumpAndSettle();

      for (final String label in <String>[
        'Title A–Z',
        'Title Z–A',
        'Recently added',
        'Recently read',
        'Author',
      ]) {
        expect(find.widgetWithText(MenuItemButton, label), findsOneWidget);
      }
      Finder checkIn(String label) => find.descendant(
        of: find.widgetWithText(MenuItemButton, label),
        matching: find.byIcon(Icons.check),
      );
      expect(checkIn('Title A–Z'), findsOneWidget);
      expect(checkIn('Author'), findsNothing);

      await tester.tap(find.text('Author'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sort'));
      await tester.pumpAndSettle();

      expect(checkIn('Author'), findsOneWidget);
      expect(checkIn('Title A–Z'), findsNothing);
    });

    testWidgets('equal sort keys fall back to the title', (
      WidgetTester tester,
    ) async {
      final List<Book> books = <Book>[
        _book('a', 'Zulu', author: 'Same', added: 1),
        _book('b', 'alpha', author: 'same', added: 1),
        _book('c', 'Mike', author: 'Same', added: 1),
      ];
      final AppPrefs prefs = await _loadPrefs(tester);
      await tester.runAsync(() => prefs.setLibrarySort(LibrarySort.author));
      await _open(tester, books: books, prefs: prefs);
      expect(_titles(tester), <String>['alpha', 'Mike', 'Zulu']);

      await tester.tap(find.byTooltip('Sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recently added'));
      await tester.pumpAndSettle();
      expect(_titles(tester), <String>['alpha', 'Mike', 'Zulu']);
    });
  });

  group('favorites (R6)', () {
    final List<Book> books = <Book>[
      _book('a', 'Loved', favorite: 1),
      _book('b', 'Plain'),
      _book('c', 'Adored', favorite: 1),
    ];

    testWidgets('the Favorites filter lists exactly the hearted books', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books);
      expect(_titles(tester), <String>['Adored', 'Loved', 'Plain']);

      await tester.tap(find.text('Favorites'));
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>['Adored', 'Loved']);
      expect(find.text('2 books'), findsOneWidget);

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(_titles(tester), hasLength(3));
    });

    testWidgets('opens on the filter it is given', (WidgetTester tester) async {
      await _open(tester, books: books, filter: LibraryFilter.favorites);

      expect(_titles(tester), <String>['Adored', 'Loved']);
    });

    testWidgets('unfavoriting through the sheet updates the view at once', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(
        tester,
        books: books,
        filter: LibraryFilter.favorites,
      );

      await tester.longPress(find.byType(BookCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unfavorite'));
      await tester.pumpAndSettle();

      expect(rig.store.favoriteCalls, <(String, bool)>[('c', false)]);
      expect(_titles(tester), <String>['Loved']);
      expect(find.text('1 book'), findsOneWidget);
    });

    testWidgets('favoriting through the sheet adds it to the view', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: books);
      await tester.tap(find.text('Favorites'));
      await tester.pumpAndSettle();
      expect(_titles(tester), hasLength(2));

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      await tester.longPress(find.widgetWithText(BookCard, 'Plain').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Favorite'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Favorites'));
      await tester.pumpAndSettle();

      expect(rig.store.favoriteCalls, <(String, bool)>[('b', true)]);
      expect(_titles(tester), <String>['Adored', 'Loved', 'Plain']);
    });
  });

  group('actions and the live list (R7)', () {
    testWidgets('deleting from a grid card removes it at once, no reload', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(
        tester,
        books: <Book>[_book('a', 'Alpha'), _book('b', 'Bravo')],
      );

      await tester.longPress(find.byType(BookCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      // Asked to confirm first: nothing is deleted yet.
      expect(rig.store.deletedIds, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(rig.store.deletedIds, <String>['a']);
      expect(rig.store.getBooksCalls, 0);
      expect(_titles(tester), <String>['Bravo']);
    });

    testWidgets('cancelling the confirmation keeps the book', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: <Book>[_book('a', 'Alpha')]);

      await tester.longPress(find.byType(BookCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(rig.store.deletedIds, isEmpty);
      expect(_titles(tester), <String>['Alpha']);
    });

    testWidgets('a book added to the store shows with no reload', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: <Book>[_book('a', 'Alpha')]);

      unawaited(rig.store.addBook(_book('n', 'Newcomer')));
      await tester.pump();

      expect(_titles(tester), <String>['Alpha', 'Newcomer']);
      expect(rig.store.getBooksCalls, 0);
    });

    testWidgets('a failed delete says so and keeps the book', (
      WidgetTester tester,
    ) async {
      final FakeBookstore store = FakeBookstore(
        books: <Book>[_book('a', 'Alpha')],
      );
      store.deleteResult = const DbFailure<void>(DbFailureReason.unknown);
      await _open(tester, store: store);

      await tester.longPress(find.byType(BookCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text("Couldn't delete the book."), findsOneWidget);
      expect(_titles(tester), <String>['Alpha']);
    });

    testWidgets('the list layout opens the same sheet from Book actions', (
      WidgetTester tester,
    ) async {
      final AppPrefs prefs = await _loadPrefs(tester);
      await tester.runAsync(() => prefs.setLibraryView(LibraryView.list));
      await _open(tester, books: <Book>[_book('a', 'Alpha')], prefs: prefs);

      await tester.tap(find.byTooltip('Book actions'));
      await tester.pumpAndSettle();

      expect(find.text('Favorite'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });

    testWidgets('has no contents or bookmark buttons', (
      WidgetTester tester,
    ) async {
      final AppPrefs prefs = await _loadPrefs(tester);
      final List<Book> books = <Book>[_book('a', 'Alpha')];
      await _open(tester, books: books, prefs: prefs);
      expect(find.byIcon(Icons.list_rounded), findsNothing);
      expect(find.byIcon(Icons.bookmark_outline_rounded), findsNothing);

      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.list_rounded), findsNothing);
      expect(find.byIcon(Icons.bookmark_outline_rounded), findsNothing);
    });
  });

  group('opening (R8)', () {
    testWidgets('tapping a grid card opens that book', (
      WidgetTester tester,
    ) async {
      final Book target = _book('b', 'Bravo');
      final _Rig rig = await _open(
        tester,
        books: <Book>[_book('a', 'Alpha'), target],
      );

      await tester.tap(find.widgetWithText(BookCard, 'Bravo').first);
      await tester.pump();

      expect(rig.spy.opened, <Book>[target]);
    });

    testWidgets('tapping a list card opens that book', (
      WidgetTester tester,
    ) async {
      final Book target = _book('a', 'Alpha');
      final _Rig rig = await _open(tester, books: <Book>[target]);
      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(BookCard, 'Alpha').first);
      await tester.pump();

      expect(rig.spy.opened, <Book>[target]);
    });
  });

  group('targets and labels (R9)', () {
    final List<Book> books = <Book>[
      _book('a', 'Alpha', favorite: 1),
      _book('b', 'Bravo'),
      _book('c', 'Charlie'),
      _book('d', 'Delta'),
    ];

    for (final bool list in <bool>[false, true]) {
      testWidgets('${list ? 'list' : 'grid'} meets the tap target guidelines', (
        WidgetTester tester,
      ) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        await _open(tester, books: books);
        if (list) {
          await tester.tap(find.byTooltip('List'));
          await tester.pumpAndSettle();
        }

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }

    testWidgets('every icon button has a tooltip', (WidgetTester tester) async {
      await _open(tester, books: books, query: 'a');
      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();

      final List<IconButton> buttons = tester
          .widgetList<IconButton>(find.byType(IconButton))
          .toList();
      // Sort, the search's clear, and a Book actions per listed book.
      expect(buttons.length, greaterThanOrEqualTo(3));
      for (final IconButton button in buttons) {
        expect(button.tooltip, isNotNull);
        expect(button.tooltip, isNotEmpty);
      }
    });

    testWidgets('the grid keeps at least 8 dp between cards', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books);

      final Rect first = _rect(tester, find.byType(BookCard).at(0));
      final Rect right = _rect(tester, find.byType(BookCard).at(1));
      final Rect below = _rect(tester, find.byType(BookCard).at(2));

      expect(right.left - first.right, greaterThanOrEqualTo(8));
      expect(below.top - first.bottom, greaterThanOrEqualTo(8));
    });

    testWidgets('the list keeps at least 8 dp between cards', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books);
      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();

      final Rect first = _rect(tester, find.byType(BookCard).at(0));
      final Rect second = _rect(tester, find.byType(BookCard).at(1));

      expect(second.top - first.bottom, greaterThanOrEqualTo(8));
    });

    testWidgets('the app bar, search and controls do not touch', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books);

      final Rect bar = _rect(tester, find.byType(AppBar));
      final Rect search = _rect(tester, find.byType(SearchBar));
      final Rect filter = _rect(
        tester,
        find.byType(SegmentedButton<LibraryFilter>),
      );
      final Rect view = _rect(
        tester,
        find.byType(SegmentedButton<LibraryView>),
      );

      expect(search.top - bar.bottom, greaterThanOrEqualTo(8));
      expect(filter.top - search.bottom, greaterThanOrEqualTo(8));
      final bool sameRow = (filter.top - view.top).abs() < 1;
      if (sameRow) {
        expect(view.left - filter.right, greaterThanOrEqualTo(8));
      } else {
        expect(view.top - filter.bottom, greaterThanOrEqualTo(8));
      }
    });
  });

  group('states (R11)', () {
    testWidgets('an empty library offers Import books and no FAB', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester);

      expect(find.text('Your library is empty'), findsOneWidget);
      expect(find.text('Import a book to start reading.'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Import books'));
      await tester.pump();

      expect(rig.spy.imports, 1);
    });

    testWidgets('an empty Favorites offers Show all books', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        books: <Book>[_book('a', 'Alpha')],
        filter: LibraryFilter.favorites,
      );

      expect(find.text('No favorites yet'), findsOneWidget);
      expect(
        find.text("Open a book's menu and choose Favorite."),
        findsOneWidget,
      );
      expect(find.byType(BookCard), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Show all books'));
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>['Alpha']);
    });

    testWidgets('a search with no match offers Clear search', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: <Book>[_book('a', 'Alpha')], query: ' zzz ');

      expect(find.text('No books match "zzz"'), findsOneWidget);
      expect(find.text('Try another title or author.'), findsOneWidget);
      expect(find.byType(BookCard), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Clear search'));
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>['Alpha']);
      expect(find.text('No books match "zzz"'), findsNothing);
    });

    testWidgets('skeleton tiles show while loading an empty library', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await _open(tester, loading: true);
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey<String>('library-skeleton-tile')),
        findsNWidgets(6),
      );
      expect(find.bySemanticsLabel('Loading books'), findsOneWidget);
      expect(find.text('Your library is empty'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      handle.dispose();
    });

    testWidgets('the skeleton gives way to the books when they arrive', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, loading: true);
      expect(
        find.byKey(const ValueKey<String>('library-skeleton-tile')),
        findsWidgets,
      );

      rig.store.seed(<Book>[_book('a', 'Alpha')]);
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('library-skeleton-tile')),
        findsNothing,
      );
      expect(_titles(tester), <String>['Alpha']);
    });

    testWidgets('a load error with no books offers Try again', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester);
      runInAction(() => rig.store.loadError = DbFailureReason.unknown);
      await tester.pump();

      expect(find.text("Couldn't load your library"), findsOneWidget);
      expect(
        find.text('Something went wrong reading your books.'),
        findsOneWidget,
      );
      expect(find.text('Your library is empty'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
      await tester.pump();

      expect(rig.store.getBooksCalls, 1);

      // A reload that succeeds clears the error and brings the books in.
      runInAction(() => rig.store.loadError = null);
      rig.store.seed(<Book>[_book('a', 'Alpha')]);
      await tester.pump();

      expect(find.text("Couldn't load your library"), findsNothing);
      expect(_titles(tester), <String>['Alpha']);
    });

    testWidgets('a cleared load error falls back to the empty state', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester);
      runInAction(() => rig.store.loadError = DbFailureReason.unknown);
      await tester.pump();
      expect(find.text("Couldn't load your library"), findsOneWidget);

      runInAction(() => rig.store.loadError = null);
      await tester.pump();

      expect(find.text("Couldn't load your library"), findsNothing);
      expect(find.text('Your library is empty'), findsOneWidget);
    });

    testWidgets('books on screen are kept when a reload fails', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: <Book>[_book('a', 'Alpha')]);
      runInAction(() => rig.store.loadError = DbFailureReason.unknown);
      await tester.pump();

      expect(find.text("Couldn't load your library"), findsNothing);
      expect(_titles(tester), <String>['Alpha']);
    });

    testWidgets('the FAB imports when the library has books', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: <Book>[_book('a', 'Alpha')]);

      await tester.tap(find.byTooltip('Import'));
      await tester.pump();

      expect(rig.spy.imports, 1);
    });

    testWidgets('the FAB is an icon-only circle named Import', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: <Book>[_book('a', 'Alpha')]);

      final FloatingActionButton fab = tester.widget<FloatingActionButton>(
        find.byType(FloatingActionButton),
      );
      expect(fab.shape, isA<CircleBorder>());
      expect(
        find.descendant(
          of: find.byType(FloatingActionButton),
          matching: find.byType(Text),
        ),
        findsNothing,
      );
      expect(fab.tooltip, 'Import');
      expect(find.byTooltip('Import'), findsOneWidget);
      expect(
        tester.getSize(find.byType(FloatingActionButton)),
        const Size(56, 56),
      );
    });
  });

  group('search (R12)', () {
    final List<Book> books = <Book>[
      _book('a', 'Dune', author: 'Frank Herbert'),
      _book('b', 'emma', author: 'Jane Austen'),
      _book('c', 'Lost', author: 'Unknown Author'),
    ];

    testWidgets('has one SearchBar and matches the title ignoring case', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books);
      expect(find.byType(SearchBar), findsOneWidget);

      await tester.enterText(find.byType(EditableText), 'DUN');
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>['Dune']);
      expect(find.text('1 book'), findsOneWidget);
    });

    testWidgets('matches the author ignoring case', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books);

      await tester.enterText(find.byType(EditableText), 'aUsTeN');
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>['emma']);
    });

    testWidgets('"unknown author" finds a book stored as "Unknown Author"', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books);

      await tester.enterText(find.byType(EditableText), 'unknown author');
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>['Lost']);
    });

    testWidgets('the clear button empties the search and shows every book', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books);
      expect(find.byTooltip('Clear search'), findsNothing);

      await tester.enterText(find.byType(EditableText), 'dune');
      await tester.pumpAndSettle();
      expect(_titles(tester), hasLength(1));

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();

      expect(_titles(tester), hasLength(3));
      expect(find.byTooltip('Clear search'), findsNothing);
    });

    testWidgets('the filter and the search apply together', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        books: <Book>[
          _book('a', 'Dune', favorite: 1),
          _book('b', 'Dune Messiah'),
        ],
        query: 'dune',
        filter: LibraryFilter.favorites,
      );

      expect(_titles(tester), <String>['Dune']);
    });
  });

  group('count and the FAB (R13)', () {
    testWidgets('reads "1 book" with one and "3 books" with three', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: <Book>[_book('a', 'Alpha')]);
      expect(find.text('1 book'), findsOneWidget);

      await _open(
        tester,
        books: <Book>[
          _book('a', 'Alpha'),
          _book('b', 'Bravo'),
          _book('c', 'Charlie'),
        ],
      );
      expect(find.text('3 books'), findsOneWidget);
    });

    for (final bool list in <bool>[false, true]) {
      testWidgets('the last ${list ? 'list' : 'grid'} card clears the FAB', (
        WidgetTester tester,
      ) async {
        await _open(
          tester,
          books: <Book>[
            for (int i = 0; i < 12; i++)
              _book('id$i', 'Book ${String.fromCharCode(65 + i)}'),
          ],
        );
        if (list) {
          await tester.tap(find.byTooltip('List'));
          await tester.pumpAndSettle();
        }

        await _scrollToEnd(tester);

        final Finder last = find.byKey(const ValueKey<String>('id11'));
        expect(last, findsOneWidget);
        final Rect card = _rect(tester, find.byType(BookCard).last);
        final Rect fab = _rect(tester, find.byType(FloatingActionButton));
        expect(card.bottom, lessThanOrEqualTo(fab.top));
      });
    }
  });

  group('text sizes (R2)', () {
    testWidgets('the screen text stays at or above its minimums', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: <Book>[_book('a', 'Alpha')], query: 'alp');

      final Map<String, double> sizes = <String, double>{};
      for (final RenderParagraph paragraph
          in tester.allRenderObjects.whereType<RenderParagraph>()) {
        final String text = paragraph.text.toPlainText();
        final double? size = paragraph.text.style?.fontSize;
        expect(size, isNotNull, reason: 'no size for "$text"');
        expect(size, greaterThanOrEqualTo(12), reason: '"$text" is too small');
        sizes[text] = size!;
      }
      expect(sizes['1 book'], greaterThanOrEqualTo(14));
      expect(sizes['All'], greaterThanOrEqualTo(14));
      expect(sizes['Favorites'], greaterThanOrEqualTo(14));
      expect(sizes['Library'], greaterThanOrEqualTo(16));
    });

    testWidgets('the search hint is at least 14 dp', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: <Book>[_book('a', 'Alpha')]);

      final RenderParagraph hint = tester.renderObject<RenderParagraph>(
        find.text('Search title or author'),
      );
      expect(hint.text.style!.fontSize, greaterThanOrEqualTo(14));
    });

    testWidgets('the empty states read 16 dp headings and 14 dp lines', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      final RenderParagraph heading = tester.renderObject<RenderParagraph>(
        find.text('Your library is empty'),
      );
      final RenderParagraph line = tester.renderObject<RenderParagraph>(
        find.text('Import a book to start reading.'),
      );
      expect(heading.text.style!.fontSize, greaterThanOrEqualTo(16));
      expect(line.text.style!.fontSize, greaterThanOrEqualTo(14));
    });
  });

  group('2x text (R3)', () {
    final List<Book> books = <Book>[
      _book(
        'a',
        'A very long title that has to wrap onto a few lines at large sizes',
        author: 'An Author With A Rather Long Name Indeed',
        favorite: 1,
      ).copyWith(progressPercent: () => 0.42),
      _book('b', 'Bravo'),
      _book('c', 'Charlie', author: 'Unknown Author'),
      _book('d', 'Delta'),
    ];

    for (final bool list in <bool>[false, true]) {
      testWidgets('the ${list ? 'list' : 'grid'} fits', (
        WidgetTester tester,
      ) async {
        final AppPrefs prefs = await _loadPrefs(tester);
        await tester.runAsync(
          () =>
              prefs.setLibraryView(list ? LibraryView.list : LibraryView.grid),
        );
        await _open(tester, books: books, prefs: prefs, textScale: 2.0);

        expect(tester.takeException(), isNull);
        expect(_titles(tester), isNotEmpty);

        await _scrollToEnd(tester);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the empty states fit', (WidgetTester tester) async {
      await _open(tester, textScale: 2.0);
      expect(tester.takeException(), isNull);

      await _open(
        tester,
        books: <Book>[_book('a', 'Alpha')],
        filter: LibraryFilter.favorites,
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);

      await _open(
        tester,
        books: <Book>[_book('a', 'Alpha')],
        query: 'a long search that matches no book at all',
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);

      await _open(tester, loading: true, textScale: 2.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the sort menu and the sheets fit', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: books, textScale: 2.0);

      await tester.tap(find.byTooltip('Sort'));
      await tester.pumpAndSettle();
      expect(find.text('Recently added'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Title A–Z'));
      await tester.pumpAndSettle();

      await tester.longPress(find.byType(BookCard).first);
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Delete'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('safe area (R16)', () {
    testWidgets('sits inside the body, and none wraps the Scaffold', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: <Book>[_book('a', 'Alpha')]);

      final Finder bodySafeArea = find.ancestor(
        of: find.byType(CustomScrollView),
        matching: find.byType(SafeArea),
      );
      expect(bodySafeArea, findsOneWidget);
      expect(
        find.descendant(of: find.byType(Scaffold), matching: bodySafeArea),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.byType(Scaffold),
          matching: find.byType(SafeArea),
        ),
        findsNothing,
      );
    });
  });

  group('colours (R10)', () {
    for (final Brightness brightness in Brightness.values) {
      test('every text pair passes 4.5:1 in ${brightness.name}', () {
        final ColorScheme c = buildTheme(brightness).colorScheme;
        // Each pair is a foreground on the surface the screen, the cards, the
        // sheet, the menu or the dialog puts it on.
        final Map<String, (Color, Color)> pairs = <String, (Color, Color)>{
          'count and empty line on the page': (c.onSurfaceVariant, c.surface),
          'empty heading on the page': (c.onSurface, c.surface),
          'app bar title on the page': (c.onSurface, c.surface),
          'app bar actions on the page': (c.onSurfaceVariant, c.surface),
          'app bar once scrolled under': (c.onSurface, c.surfaceContainer),
          'search text': (c.onSurface, c.surfaceContainerHigh),
          'search hint': (c.onSurfaceVariant, c.surfaceContainerHigh),
          'selected segment': (c.onSecondaryContainer, c.secondaryContainer),
          'unselected segment': (c.onSurface, c.surface),
          'FAB': (c.onPrimaryContainer, c.primaryContainer),
          'empty-state button': (c.onPrimary, c.primary),
          'card title': (c.onSurface, c.surfaceContainerLow),
          'card author and percent': (
            c.onSurfaceVariant,
            c.surfaceContainerLow,
          ),
          'lead card title': (c.onSurface, c.surfaceContainerHigh),
          'lead card author': (c.onSurfaceVariant, c.surfaceContainerHigh),
          'cover placeholder': (c.onSurfaceVariant, c.surfaceContainerHighest),
          'sort menu item': (c.onSurface, c.surfaceContainer),
          'sort menu check': (c.onSurfaceVariant, c.surfaceContainer),
          'sheet title and item': (c.onSurface, c.surfaceContainer),
          'sheet icon': (c.onSurfaceVariant, c.surfaceContainer),
          'dialog title and body': (c.onSurface, c.surfaceContainerHigh),
          'dialog Cancel': (c.primary, c.surfaceContainerHigh),
          'dialog Delete': (c.onError, c.error),
        };

        for (final MapEntry<String, (Color, Color)> pair in pairs.entries) {
          expect(
            contrastRatio(pair.value.$1, pair.value.$2),
            greaterThanOrEqualTo(4.5),
            reason: '${pair.key} in ${brightness.name}',
          );
        }
      });

      test('the progress bar passes 3:1 in ${brightness.name}', () {
        final ColorScheme c = buildTheme(brightness).colorScheme;

        expect(
          contrastRatio(c.primary, c.surfaceContainerLow),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(c.primary, c.surfaceContainerHigh),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(c.primary, c.secondaryContainer),
          greaterThanOrEqualTo(3.0),
        );
      });
    }
  });

  group('Remove on the error view (DEF-3)', () {
    late db.AppDatabase database;
    late Bookstore store;
    late Directory dir;

    setUp(() {
      database = db.AppDatabase.forTesting(NativeDatabase.memory());
      store = Bookstore();
      dir = Directory.systemTemp.createTempSync('library_remove_test');
    });

    tearDown(() async {
      await database.close();
      dir.deleteSync(recursive: true);
    });

    /// Two real books, Alpha and Bravo, in a real store over an in-memory
    /// database. Alpha's file is then deleted, so opening it shows the missing
    /// file's error view.
    Future<void> seedStore(WidgetTester tester) async {
      await tester.runAsync(() async {
        await DatabaseService.initialize(database);
        for (final String id in <String>['a', 'b']) {
          final String path = p.join(dir.path, '$id.epub');
          File(path).writeAsStringSync('content of $id');
          final DbResult<void> added = await DatabaseService.addBook(
            testBook(
              id: id,
              title: id == 'a' ? 'Alpha' : 'Bravo',
            ).copyWith(filePath: path, contentHash: () => null),
          );
          expect(added, isA<DbOk<void>>());
        }
        await store.getBooks();
        File(p.join(dir.path, 'a.epub')).deleteSync();
      });
    }

    /// A Library over the real [store], whose taps go through the real
    /// [openBook] and its error view.
    Future<void> pumpLibrary(WidgetTester tester) async {
      final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
      final AppPrefs prefs = await _loadPrefs(tester);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: buildTheme(Brightness.light),
          home: Library(
            store: store,
            prefs: prefs,
            openBook: (Book book) => openBook(
              book,
              navigator: navigator.currentState,
              removeBook: store.deleteBook,
              adapterFactory: (Book b, _) => FakeReaderAdapter(),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> removeFromErrorView(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(BookCard, 'Alpha').first);
      await tester.pumpAndSettle();
      expect(find.text("This book's file is missing."), findsOneWidget);
      expect(
        find.byType(Library),
        findsNothing,
        reason: 'the error view is on top',
      );

      await tester.tap(find.text('Remove from library'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Remove'));
      await tester.pump();
      // The delete reaches the disk, which the fake clock doesn't wait for.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
    }

    void expectBackOnLibraryWithoutAlpha(WidgetTester tester) {
      expect(find.text("This book's file is missing."), findsNothing);
      expect(find.text('Library'), findsOneWidget);
      expect(_titles(tester), <String>['Bravo']);
      expect(find.text('1 book'), findsOneWidget);
      expect(store.books.map((Book b) => b.id), <String>['b']);
    }

    testWidgets('the book is dropped and Library stays on screen', (
      WidgetTester tester,
    ) async {
      await seedStore(tester);
      await pumpLibrary(tester);
      expect(_titles(tester), <String>['Alpha', 'Bravo']);
      expect(find.text('2 books'), findsOneWidget);

      await removeFromErrorView(tester);

      expectBackOnLibraryWithoutAlpha(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a book whose row is already gone closes it and is dropped', (
      WidgetTester tester,
    ) async {
      await seedStore(tester);
      await pumpLibrary(tester);
      // The row goes underneath the store, so the tile is stale.
      await tester.runAsync(() => database.deleteBook('a'));
      expect(_titles(tester), <String>['Alpha', 'Bravo']);

      await removeFromErrorView(tester);

      expectBackOnLibraryWithoutAlpha(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('themes', () {
    for (final Brightness brightness in Brightness.values) {
      testWidgets('builds in ${brightness.name} with no error', (
        WidgetTester tester,
      ) async {
        await _open(
          tester,
          books: <Book>[_book('a', 'Alpha', favorite: 1, read: 2)],
          brightness: brightness,
        );

        expect(tester.takeException(), isNull);
        expect(find.byType(BookCard), findsOneWidget);
      });
    }
  });
}
