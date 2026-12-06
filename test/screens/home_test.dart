import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/screens/home.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/book_card.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobx/mobx.dart';

import '../widgets/test_books.dart';
import 'fake_bookstore.dart';

/// Records what Home asked for.
class _Spy {
  final List<Book> opened = <Book>[];
  int imports = 0;
  int searches = 0;

  Future<void> open(Book book) async => opened.add(book);

  Future<void> import() async => imports++;

  void search() => searches++;
}

/// The pieces of one Home under test.
class _Rig {
  _Rig(this.store, this.spy);

  final FakeBookstore store;
  final _Spy spy;
}

/// Pumps a Home over [books] on a 360 x 800 dp screen, the size the app is
/// locked to.
Future<_Rig> _open(
  WidgetTester tester, {
  List<Book> books = const <Book>[],
  bool loading = false,
  bool failed = false,
  bool withSearch = true,
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
}) async {
  final FakeBookstore fake = FakeBookstore();
  fake.seed(books, loading: loading);
  if (failed) {
    runInAction(() => fake.loadError = DbFailureReason.unknown);
  }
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
      home: Home(
        // A new key, so a second pump builds a new screen, not an update.
        key: UniqueKey(),
        store: fake,
        openBook: spy.open,
        importBooks: spy.import,
        onSearch: withSearch ? spy.search : null,
      ),
    ),
  );
  await tester.pump();
  return _Rig(fake, spy);
}

Book _book(
  String id,
  String title, {
  String author = 'Frank Herbert',
  int added = 1,
  int? read,
}) {
  return testBook(id: id, title: title, author: author).copyWith(
    addedDate: DateTime(2026, 12, added),
    lastRead: () => read == null ? null : DateTime(2026, 12, read),
  );
}

bool _isLead(Widget widget) {
  return widget is BookCard && widget.emphasis == BookCardEmphasis.lead;
}

Finder _leadCard() => find.byWidgetPredicate(_isLead);

/// The titles of the cards that aren't the lead, in screen order.
List<String> _recentTitles(WidgetTester tester) {
  return tester
      .widgetList<BookCard>(find.byType(BookCard))
      .where((BookCard card) => card.emphasis == BookCardEmphasis.standard)
      .map((BookCard card) => card.book.title)
      .toList();
}

Future<void> _scrollToEnd(WidgetTester tester) async {
  for (int i = 0; i < 4; i++) {
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
  }
}

/// Books with a last-read one: 'b' was read most recently.
List<Book> _readBooks() {
  return <Book>[
    _book('a', 'Alpha', added: 1, read: 2),
    _book('b', 'Bravo', added: 2, read: 5),
    _book('c', 'Charlie', added: 3),
  ];
}

void main() {
  group('layout (R2)', () {
    testWidgets('leads with the last-read book and its Resume button', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _readBooks());

      expect(find.text('Continue reading'), findsOneWidget);
      expect(_leadCard(), findsOneWidget);
      final BookCard lead = tester.widget<BookCard>(_leadCard());
      expect(lead.book.id, 'b');
      expect(lead.layout, BookCardLayout.list);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.text('Recently added'), findsOneWidget);
    });

    testWidgets('has no greeting, count cards, View All or drawer', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _readBooks());

      for (final String gone in <String>[
        'Total Books',
        'Reading',
        'Favorites',
        'Good Morning',
        'Good Afternoon',
        'Good Evening',
        'View All',
        'Exit',
      ]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      expect(find.byType(Drawer), findsNothing);
      expect(find.byIcon(Icons.menu_rounded), findsNothing);
      expect(find.byIcon(Icons.menu), findsNothing);
    });

    testWidgets('no text has a double space', (WidgetTester tester) async {
      await _open(tester, books: _readBooks());

      for (final RenderParagraph paragraph
          in tester.allRenderObjects.whereType<RenderParagraph>()) {
        final String text = paragraph.text.toPlainText();
        expect(text.contains('  '), isFalse, reason: '"$text"');
      }
    });

    testWidgets('shows only Recently added when nothing has been read', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        books: <Book>[_book('a', 'Alpha'), _book('b', 'Bravo', added: 2)],
      );

      expect(find.text('Continue reading'), findsNothing);
      expect(find.text('Resume'), findsNothing);
      expect(_leadCard(), findsNothing);
      expect(find.text('Recently added'), findsOneWidget);
      expect(_recentTitles(tester), <String>['Bravo', 'Alpha']);
    });

    testWidgets('Recently added lists the newest five, newest first', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        books: <Book>[
          for (int i = 1; i <= 7; i++) _book('id$i', 'Book $i', added: i),
        ],
      );

      expect(_recentTitles(tester), <String>[
        'Book 7',
        'Book 6',
        'Book 5',
        'Book 4',
        'Book 3',
      ]);
    });

    testWidgets('the last-read book may also be in Recently added', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        books: <Book>[
          _book('a', 'Alpha', added: 1),
          _book('b', 'Bravo', added: 9, read: 3),
        ],
      );

      expect(tester.widget<BookCard>(_leadCard()).book.id, 'b');
      expect(_recentTitles(tester), <String>['Bravo', 'Alpha']);
    });
  });

  group('opening', () {
    testWidgets('Resume opens the last-read book', (WidgetTester tester) async {
      final _Rig rig = await _open(tester, books: _readBooks());

      await tester.tap(find.text('Resume'));
      await tester.pump();

      expect(rig.spy.opened.map((Book book) => book.id), <String>['b']);
    });

    testWidgets('tapping the lead card opens the book', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: _readBooks());

      await tester.tap(_leadCard());
      await tester.pump();

      expect(rig.spy.opened.map((Book book) => book.id), <String>['b']);
    });

    testWidgets('tapping a recent card opens that book', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: _readBooks());

      await tester.tap(find.byKey(const ValueKey<String>('recent-a')));
      await tester.pump();

      expect(rig.spy.opened.map((Book book) => book.id), <String>['a']);
    });

    testWidgets('a card menu opens the book actions sheet', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _readBooks());

      await tester.tap(
        find.descendant(
          of: _leadCard(),
          matching: find.byTooltip('Book actions'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Delete'), findsWidgets);
    });
  });

  group('search (R3)', () {
    testWidgets('the Search button calls onSearch', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: _readBooks());

      await tester.tap(find.byTooltip('Search'));
      await tester.pump();

      expect(rig.spy.searches, 1);
    });

    testWidgets('the Search button is absent on an empty library', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      expect(find.byTooltip('Search'), findsNothing);
    });

    testWidgets('the Search button is absent without onSearch', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _readBooks(), withSearch: false);

      expect(find.byTooltip('Search'), findsNothing);
    });

    testWidgets('the Search button appears when a book arrives', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester);
      expect(find.byTooltip('Search'), findsNothing);

      rig.store.seed(_readBooks());
      await tester.pump();

      expect(find.byTooltip('Search'), findsOneWidget);
    });
  });

  group('states', () {
    testWidgets('the empty state imports and shows no FAB', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester);

      expect(find.text('Your library is empty'), findsOneWidget);
      expect(find.text('Import a book to start reading.'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.text('Continue reading'), findsNothing);

      await tester.tap(find.text('Import books'));
      await tester.pump();

      expect(rig.spy.imports, 1);
    });

    testWidgets('loading shows a still placeholder', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await _open(tester, loading: true);

      expect(
        find.byKey(const ValueKey<String>('home-loading-placeholder')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Loading your books'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Your library is empty'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      // Nothing is left animating.
      expect(tester.hasRunningAnimations, isFalse);
      handle.dispose();
    });

    testWidgets('an error offers Try again', (WidgetTester tester) async {
      final _Rig rig = await _open(tester, failed: true);

      expect(find.text("Couldn't load your library"), findsOneWidget);
      expect(
        find.text('Something went wrong reading your books.'),
        findsOneWidget,
      );
      expect(find.text('Your library is empty'), findsNothing);

      await tester.tap(find.text('Try again'));
      await tester.pump();

      expect(rig.store.getBooksCalls, 1);
    });

    testWidgets('books on screen are kept when a reload fails', (
      WidgetTester tester,
    ) async {
      final _Rig rig = await _open(tester, books: _readBooks());
      runInAction(() => rig.store.loadError = DbFailureReason.unknown);
      await tester.pump();

      expect(find.text("Couldn't load your library"), findsNothing);
      expect(find.text('Continue reading'), findsOneWidget);
    });

    testWidgets('the state follows the store', (WidgetTester tester) async {
      final _Rig rig = await _open(tester, loading: true);
      expect(find.text('Continue reading'), findsNothing);

      rig.store.seed(_readBooks());
      await tester.pump();

      expect(find.text('Continue reading'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('home-loading-placeholder')),
        findsNothing,
      );
    });
  });

  group('Import button', () {
    testWidgets('has no hero tag, so it can share a route (A1)', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _readBooks());

      final FloatingActionButton fab = tester.widget<FloatingActionButton>(
        find.byType(FloatingActionButton),
      );
      expect(fab.heroTag, isNull);
    });

    testWidgets('calls the import seam', (WidgetTester tester) async {
      final _Rig rig = await _open(tester, books: _readBooks());

      expect(find.byTooltip('Import'), findsOneWidget);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pump();

      expect(rig.spy.imports, 1);
    });

    testWidgets('is an icon-only circle named Import', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _readBooks());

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

    testWidgets('the last card clears it', (WidgetTester tester) async {
      await _open(
        tester,
        books: <Book>[
          for (int i = 1; i <= 8; i++)
            _book('id$i', 'Book $i', added: i, read: i == 8 ? 8 : null),
        ],
      );

      await _scrollToEnd(tester);

      final ScrollableState scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable),
      );
      expect(scrollable.position.pixels, greaterThan(0));
      final Rect card = tester.getRect(find.byType(BookCard).last);
      final Rect fab = tester.getRect(find.byType(FloatingActionButton));
      expect(card.bottom, lessThanOrEqualTo(fab.top));
    });
  });

  group('safe area (R7)', () {
    testWidgets('sits inside the Scaffold body', (WidgetTester tester) async {
      await _open(tester, books: _readBooks());

      final Finder aroundContent = find.ancestor(
        of: find.byType(CustomScrollView),
        matching: find.byType(SafeArea),
      );
      expect(aroundContent, findsOneWidget);
      expect(
        find.descendant(of: find.byType(Scaffold), matching: aroundContent),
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

  group('text sizes (R6)', () {
    testWidgets('the screen text stays at or above its minimums', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        books: <Book>[
          _book('a', 'Alpha', read: 2).copyWith(progressPercent: () => 0.42),
        ],
      );

      final Map<String, double> sizes = <String, double>{};
      for (final RenderParagraph paragraph
          in tester.allRenderObjects.whereType<RenderParagraph>()) {
        final String text = paragraph.text.toPlainText();
        final double? size = paragraph.text.style?.fontSize;
        expect(size, isNotNull, reason: 'no size for "$text"');
        expect(size, greaterThanOrEqualTo(12), reason: '"$text" is too small');
        sizes[text] = size!;
      }
      expect(sizes['Arcana'], greaterThanOrEqualTo(16));
      expect(sizes['Continue reading'], greaterThanOrEqualTo(16));
      expect(sizes['Recently added'], greaterThanOrEqualTo(16));
      expect(sizes['Alpha'], greaterThanOrEqualTo(16));
      expect(sizes['Frank Herbert'], greaterThanOrEqualTo(14));
      expect(sizes['42%'], greaterThanOrEqualTo(14));
      expect(sizes['Resume'], greaterThanOrEqualTo(14));
    });

    testWidgets('the empty and error states read 16 dp headings', (
      WidgetTester tester,
    ) async {
      await _open(tester);
      RenderParagraph heading = tester.renderObject<RenderParagraph>(
        find.text('Your library is empty'),
      );
      RenderParagraph line = tester.renderObject<RenderParagraph>(
        find.text('Import a book to start reading.'),
      );
      expect(heading.text.style!.fontSize, greaterThanOrEqualTo(16));
      expect(line.text.style!.fontSize, greaterThanOrEqualTo(14));

      await _open(tester, failed: true);
      heading = tester.renderObject<RenderParagraph>(
        find.text("Couldn't load your library"),
      );
      line = tester.renderObject<RenderParagraph>(
        find.text('Something went wrong reading your books.'),
      );
      expect(heading.text.style!.fontSize, greaterThanOrEqualTo(16));
      expect(line.text.style!.fontSize, greaterThanOrEqualTo(14));
    });
  });

  group('2x text (R6)', () {
    final List<Book> long = <Book>[
      _book(
        'a',
        'A very long title that has to wrap onto a few lines at large sizes',
        author: 'An Author With A Rather Long Name Indeed',
        added: 1,
        read: 4,
      ).copyWith(progressPercent: () => 0.42),
      _book('b', 'Bravo', added: 2),
      _book('c', 'Charlie', author: 'Unknown Author', added: 3),
      _book('d', 'Delta', added: 4, read: 2),
      _book('e', 'Echo', added: 5),
      _book('f', 'Foxtrot', added: 6),
    ];

    testWidgets('the book list fits and the headings keep their lines', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: long, textScale: 2.0);

      expect(tester.takeException(), isNull);
      expect(find.text('Resume'), findsOneWidget);
      _expectOneLine(tester, <String>[
        'Arcana',
        'Continue reading',
        'Recently added',
      ]);

      await _scrollToEnd(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the empty, loading and error states fit', (
      WidgetTester tester,
    ) async {
      await _open(tester, textScale: 2.0);
      expect(tester.takeException(), isNull);
      _expectOneLine(tester, <String>['Arcana']);

      await _open(tester, loading: true, textScale: 2.0);
      expect(tester.takeException(), isNull);
      _expectOneLine(tester, <String>['Arcana']);

      await _open(tester, failed: true, textScale: 2.0);
      expect(tester.takeException(), isNull);
      _expectOneLine(tester, <String>['Arcana']);
    });

    testWidgets('the dark theme fits too', (WidgetTester tester) async {
      await _open(
        tester,
        books: long,
        textScale: 2.0,
        brightness: Brightness.dark,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('targets (R6)', () {
    testWidgets('meet the tap target guidelines with books', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await _open(tester, books: _readBooks());

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}

/// Fails when any of [texts] was cut short by its line limit.
void _expectOneLine(WidgetTester tester, List<String> texts) {
  for (final String text in texts) {
    final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
      find.text(text),
    );
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: '"$text" lost text to its line limit',
    );
  }
}
