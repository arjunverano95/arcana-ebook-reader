import 'dart:async';

import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmarks_tab.dart';
import 'package:arcana_ebook_reader/reader/sheets/contents_sheet.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../shell/fake_reader_adapter.dart';

ReadingPosition _pageAt(int page, [int count = 100]) =>
    ReadingPosition.page(page: page, pageCount: count);

ContentsEntry _pageEntry(String title, int page, [int count = 100]) =>
    ContentsEntry(title: title, target: _pageAt(page, count));

ContentsEntry _epubEntry(
  String title,
  String href, [
  List<ContentsEntry> children = const <ContentsEntry>[],
]) => ContentsEntry(
  title: title,
  target: ReadingPosition.epub(href: href),
  children: children,
);

ReaderProgress _pageProgress(int page, [int count = 100]) =>
    ReaderProgress(position: _pageAt(page, count));

ReaderProgress _epubProgress(String? href, {String? chapterTitle}) =>
    ReaderProgress(
      position: ReadingPosition.epub(href: href, totalProgression: 0.5),
      chapterTitle: chapterTitle,
    );

Bookmark _mark(int id, {String title = '', required ReadingPosition position}) {
  return Bookmark(
    id: id,
    bookId: 'book',
    title: title,
    locator: position.encode(),
    createdAt: DateTime(2026, 12, 5),
  );
}

/// An in-memory store with a remove that can be made to fail.
class FakeBookmarkStore extends BookmarkStore {
  FakeBookmarkStore([List<Bookmark> items = const <Bookmark>[]])
    : items = List<Bookmark>.of(items);

  List<Bookmark> items;
  bool failRemove = false;

  @override
  Future<DbResult<List<Bookmark>>> list() async =>
      DbOk<List<Bookmark>>(List<Bookmark>.of(items));

  @override
  Future<DbResult<Bookmark?>> at(ReadingPosition position) async {
    for (final Bookmark b in items) {
      final ReadingPosition? place = ReadingPosition.decode(b.locator);
      if (place != null && place.samePlace(position)) {
        return DbOk<Bookmark?>(b);
      }
    }
    return const DbOk<Bookmark?>(null);
  }

  @override
  Future<DbResult<int>> add(
    ReadingPosition position, {
    required String title,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<DbResult<void>> remove(int id) async {
    if (failRemove) return const DbFailure<void>(DbFailureReason.unknown);
    items = items.where((Bookmark b) => b.id != id).toList();
    notifyListeners();
    return const DbOk<void>(null);
  }
}

/// A fake adapter whose contents() a test controls.
class _TocAdapter extends FakeReaderAdapter {
  _TocAdapter(this._contents);

  final Future<List<ContentsEntry>> Function() _contents;
  int contentsCalls = 0;

  @override
  Future<List<ContentsEntry>> contents() {
    contentsCalls++;
    return _contents();
  }
}

_TocAdapter _adapterOf(List<ContentsEntry> entries) =>
    _TocAdapter(() async => entries);

Widget _app({
  required ReaderAdapter adapter,
  required BookmarkStore store,
  ReaderProgress? progress,
}) {
  return MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Scaffold(
      body: Builder(
        builder: (BuildContext context) =>
            ContentsButton(adapter: adapter, progress: progress, store: store),
      ),
    ),
  );
}

Future<void> _open(
  WidgetTester tester, {
  required ReaderAdapter adapter,
  BookmarkStore? store,
  ReaderProgress? progress,
}) async {
  await tester.pumpWidget(
    _app(
      adapter: adapter,
      store: store ?? FakeBookmarkStore(),
      progress: progress,
    ),
  );
  await tester.tap(find.byType(ContentsButton));
  await tester.pumpAndSettle();
}

Finder get _tabBarBookmarks =>
    find.descendant(of: find.byType(TabBar), matching: find.text('Bookmarks'));

void main() {
  group('flattenContents', () {
    test('goes depth-first, a parent before its children, with depths', () {
      final List<(ContentsEntry, int)> flat = flattenContents(<ContentsEntry>[
        _epubEntry('A', 'a.html', <ContentsEntry>[
          _epubEntry('A1', 'a1.html', <ContentsEntry>[
            _epubEntry('A1a', 'a1a.html'),
          ]),
          _epubEntry('A2', 'a2.html'),
        ]),
        _epubEntry('B', 'b.html'),
      ]);

      expect(
        flat.map(((ContentsEntry, int) e) => (e.$1.title, e.$2)).toList(),
        <(String, int)>[('A', 0), ('A1', 1), ('A1a', 2), ('A2', 1), ('B', 0)],
      );
    });

    test('an empty list is empty', () {
      expect(flattenContents(const <ContentsEntry>[]), isEmpty);
    });
  });

  group('currentContentsIndex', () {
    final List<ContentsEntry> pages = <ContentsEntry>[
      _pageEntry('One', 1),
      _pageEntry('Two', 10),
      _pageEntry('Three', 20),
    ];

    test('is null without progress', () {
      expect(currentContentsIndex(pages, null), isNull);
    });

    test('a page between two entries is in the earlier one', () {
      expect(currentContentsIndex(pages, _pageProgress(15)), 1);
    });

    test('a page exactly on an entry is that entry', () {
      expect(currentContentsIndex(pages, _pageProgress(20)), 2);
      expect(currentContentsIndex(pages, _pageProgress(1)), 0);
    });

    test('a page after the last entry is the last', () {
      expect(currentContentsIndex(pages, _pageProgress(99)), 2);
    });

    test('a page before the first entry is none', () {
      final List<ContentsEntry> late = <ContentsEntry>[
        _pageEntry('Intro', 5),
        _pageEntry('Body', 9),
      ];
      expect(currentContentsIndex(late, _pageProgress(2)), isNull);
    });

    test('a tie on the target page is the last in order', () {
      final List<ContentsEntry> tied = <ContentsEntry>[
        _pageEntry('Part', 3),
        _pageEntry('Chapter', 3),
        _pageEntry('Later', 8),
      ];
      expect(currentContentsIndex(tied, _pageProgress(5)), 1);
    });

    test('the greatest page wins over a later entry with a smaller page', () {
      final List<ContentsEntry> unordered = <ContentsEntry>[
        _pageEntry('A', 4),
        _pageEntry('B', 2),
      ];
      expect(currentContentsIndex(unordered, _pageProgress(6)), 0);
    });

    test('an empty list gives none', () {
      expect(
        currentContentsIndex(const <ContentsEntry>[], _pageProgress(3)),
        isNull,
      );
    });

    final List<ContentsEntry> epub = <ContentsEntry>[
      _epubEntry('Cover', 'cover.xhtml'),
      _epubEntry('One', 'text/ch1.xhtml'),
      _epubEntry('Two', 'text/ch2.xhtml'),
      _epubEntry('Two again', 'text/ch2.xhtml#second'),
    ];

    test('an EPUB position with the same href is that entry', () {
      expect(currentContentsIndex(epub, _epubProgress('text/ch1.xhtml')), 1);
    });

    test('a #fragment on either side is dropped, and the last entry wins', () {
      expect(
        currentContentsIndex(epub, _epubProgress('text/ch2.xhtml#top')),
        3,
      );
    });

    test('a position path ending with the target path matches', () {
      expect(
        currentContentsIndex(epub, _epubProgress('OEBPS/text/ch1.xhtml')),
        1,
      );
    });

    test('a target path ending with the position path matches', () {
      final List<ContentsEntry> deep = <ContentsEntry>[
        _epubEntry('Deep', 'OEBPS/text/ch9.xhtml'),
      ];
      expect(currentContentsIndex(deep, _epubProgress('ch9.xhtml')), 0);
      expect(currentContentsIndex(deep, _epubProgress('text/ch9.xhtml')), 0);
    });

    test('a suffix that is not at a path boundary does not match', () {
      final List<ContentsEntry> files = <ContentsEntry>[
        _epubEntry('Ten', 'ch10.xhtml'),
      ];
      expect(currentContentsIndex(files, _epubProgress('h10.xhtml')), isNull);
    });

    test('with no href match, the chapter title is the match', () {
      expect(
        currentContentsIndex(
          epub,
          _epubProgress('other.xhtml', chapterTitle: '  One '),
        ),
        1,
      );
      expect(
        currentContentsIndex(epub, _epubProgress(null, chapterTitle: 'Two')),
        2,
      );
    });

    test('the href match wins over the title', () {
      expect(
        currentContentsIndex(
          epub,
          _epubProgress('text/ch1.xhtml', chapterTitle: 'Two'),
        ),
        1,
      );
    });

    test('the last entry with the title wins', () {
      final List<ContentsEntry> dup = <ContentsEntry>[
        _epubEntry('Notes', 'n1.xhtml'),
        _epubEntry('Notes', 'n2.xhtml'),
      ];
      expect(
        currentContentsIndex(dup, _epubProgress(null, chapterTitle: 'Notes')),
        1,
      );
    });

    test('nothing matching, or a blank title, is none', () {
      expect(
        currentContentsIndex(epub, _epubProgress('x.xhtml', chapterTitle: 'Z')),
        isNull,
      );
      expect(
        currentContentsIndex(epub, _epubProgress('x.xhtml', chapterTitle: ' ')),
        isNull,
      );
      expect(currentContentsIndex(epub, _epubProgress(null)), isNull);
    });
  });

  group('the button', () {
    testWidgets('shows the Contents icon and tooltip, and is enabled', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        _app(
          adapter: _adapterOf(const <ContentsEntry>[]),
          store: FakeBookmarkStore(),
        ),
      );

      expect(find.byIcon(Icons.toc), findsOneWidget);
      expect(find.byTooltip('Contents and bookmarks'), findsOneWidget);
      final IconButton button = tester.widget(find.byType(IconButton));
      expect(button.onPressed, isNotNull);
    });

    testWidgets('contentsSlotFor builds a ContentsButton', (
      WidgetTester tester,
    ) async {
      final FakeReaderAdapter adapter = FakeReaderAdapter();
      final FakeBookmarkStore store = FakeBookmarkStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(
            builder: (BuildContext context) =>
                contentsSlotFor(store)(context, adapter, _pageProgress(2)),
          ),
        ),
      );

      final ContentsButton button = tester.widget(find.byType(ContentsButton));
      expect(button.adapter, same(adapter));
      expect(button.store, same(store));
      expect(button.progress?.position, _pageAt(2));
    });
  });

  group('the sheet with a table of contents', () {
    final List<ContentsEntry> toc = <ContentsEntry>[
      _epubEntry('Preface', 'preface.html'),
      _epubEntry('Part One', 'part1.html', <ContentsEntry>[
        _epubEntry('Chapter 1', 'ch1.html'),
        _epubEntry('Chapter 2', 'ch2.html'),
      ]),
    ];

    testWidgets('opens as a modal bottom sheet', (WidgetTester tester) async {
      await _open(tester, adapter: _adapterOf(toc));

      expect(find.byType(BottomSheet), findsOneWidget);
    });

    testWidgets('shows an indicator while contents() is pending', (
      WidgetTester tester,
    ) async {
      final Completer<List<ContentsEntry>> pending =
          Completer<List<ContentsEntry>>();
      final _TocAdapter adapter = _TocAdapter(() => pending.future);
      await tester.pumpWidget(
        _app(adapter: adapter, store: FakeBookmarkStore()),
      );
      await tester.tap(find.byType(ContentsButton));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      expect(find.text('Bookmarks'), findsNothing);

      pending.complete(toc);
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(TabBar), findsOneWidget);
      expect(adapter.contentsCalls, 1);
    });

    testWidgets('has both tabs and opens on Contents', (
      WidgetTester tester,
    ) async {
      await _open(tester, adapter: _adapterOf(toc));

      expect(find.byType(TabBar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TabBar),
          matching: find.text('Contents'),
        ),
        findsOneWidget,
      );
      expect(_tabBarBookmarks, findsOneWidget);
      expect(find.text('Preface'), findsOneWidget);
      expect(find.byType(BookmarksTab), findsNothing);
    });

    testWidgets('indents nested entries', (WidgetTester tester) async {
      await _open(tester, adapter: _adapterOf(toc));

      final double parent = tester.getTopLeft(find.text('Part One')).dx;
      final double child = tester.getTopLeft(find.text('Chapter 1')).dx;
      expect(child, greaterThan(parent));
      expect(child - parent, 16);
    });

    testWidgets('marks the current entry and no other', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        adapter: _adapterOf(toc),
        progress: _epubProgress('ch2.html#x'),
      );

      ListTile tile(String title) =>
          tester.widget(find.widgetWithText(ListTile, title));
      expect(tile('Chapter 2').selected, isTrue);
      expect(tile('Chapter 1').selected, isFalse);
      expect(tile('Part One').selected, isFalse);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      // The marker sits in the current row.
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Chapter 2'),
          matching: find.byIcon(Icons.chevron_right),
        ),
        findsOneWidget,
      );
    });

    testWidgets('keeps titles aligned whether or not a row is marked', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        adapter: _adapterOf(toc),
        progress: _epubProgress('preface.html'),
      );

      expect(
        tester.getTopLeft(find.text('Preface')).dx,
        tester.getTopLeft(find.text('Part One')).dx,
      );
    });

    testWidgets('marks nothing without a position', (
      WidgetTester tester,
    ) async {
      await _open(tester, adapter: _adapterOf(toc));

      expect(find.byIcon(Icons.chevron_right), findsNothing);
      expect(
        tester
            .widgetList<ListTile>(find.byType(ListTile))
            .where((ListTile t) => t.selected),
        isEmpty,
      );
    });

    testWidgets('a blank title shows Untitled', (WidgetTester tester) async {
      await _open(
        tester,
        adapter: _adapterOf(<ContentsEntry>[
          _epubEntry('  ', 'blank.html'),
          _epubEntry('Named', 'named.html'),
        ]),
      );

      expect(find.text('Untitled'), findsOneWidget);
    });

    testWidgets('tapping a nested entry closes the sheet and goes there', (
      WidgetTester tester,
    ) async {
      final _TocAdapter adapter = _adapterOf(toc);
      await _open(tester, adapter: adapter);

      await tester.tap(find.text('Chapter 2'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(adapter.goToCalls, <ReadingPosition>[
        const ReadingPosition.epub(href: 'ch2.html'),
      ]);
    });

    testWidgets('tapping a top-level entry goes there too', (
      WidgetTester tester,
    ) async {
      final _TocAdapter adapter = _adapterOf(toc);
      await _open(tester, adapter: adapter);

      await tester.tap(find.text('Part One'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(adapter.goToCalls, <ReadingPosition>[
        const ReadingPosition.epub(href: 'part1.html'),
      ]);
    });

    testWidgets('scrolls a current entry far down the list into view', (
      WidgetTester tester,
    ) async {
      final List<ContentsEntry> long = <ContentsEntry>[
        for (int i = 0; i < 60; i++) _pageEntry('Entry $i', i + 1, 60),
      ];
      await _open(
        tester,
        adapter: _adapterOf(long),
        progress: _pageProgress(56, 60),
      );

      final Rect sheet = tester.getRect(find.byType(BottomSheet));
      final Rect row = tester.getRect(
        find.widgetWithText(ListTile, 'Entry 55'),
      );
      expect(row.top, greaterThanOrEqualTo(sheet.top));
      expect(row.bottom, lessThanOrEqualTo(sheet.bottom));
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Entry 55'))
            .selected,
        isTrue,
      );
      // The top of the list is out of view.
      expect(
        tester.getRect(find.widgetWithText(ListTile, 'Entry 0')).bottom,
        lessThan(sheet.top),
      );
    });

    testWidgets('the Bookmarks tab shows the store, empty here', (
      WidgetTester tester,
    ) async {
      await _open(tester, adapter: _adapterOf(toc));

      await tester.tap(_tabBarBookmarks);
      await tester.pumpAndSettle();

      expect(find.byType(BookmarksTab), findsOneWidget);
      expect(find.text('No bookmarks yet'), findsOneWidget);
    });

    testWidgets('tapping a bookmark closes the sheet and goes there', (
      WidgetTester tester,
    ) async {
      const ReadingPosition place = ReadingPosition.epub(
        cfi: 'cfi-9',
        href: 'ch2.html',
        totalProgression: 0.4,
      );
      final _TocAdapter adapter = _adapterOf(toc);
      await _open(
        tester,
        adapter: adapter,
        store: FakeBookmarkStore(<Bookmark>[
          _mark(1, title: 'My place', position: place),
        ]),
      );

      await tester.tap(_tabBarBookmarks);
      await tester.pumpAndSettle();
      await tester.tap(find.text('My place'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(adapter.goToCalls, <ReadingPosition>[place]);
    });

    testWidgets('is about three quarters of the screen high', (
      WidgetTester tester,
    ) async {
      await _open(tester, adapter: _adapterOf(toc));

      final double screen =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
        tester.getSize(find.byType(BottomSheet)).height,
        closeTo(screen * 0.75, 1),
      );
    });
  });

  group('the sheet without a table of contents', () {
    void expectBookmarksOnly(WidgetTester tester) {
      expect(find.byType(TabBar), findsNothing);
      expect(find.text('Bookmarks'), findsOneWidget);
      expect(find.text('Contents'), findsNothing);
      expect(find.byType(BookmarksTab), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    }

    testWidgets('an empty contents() shows only Bookmarks', (
      WidgetTester tester,
    ) async {
      await _open(tester, adapter: _adapterOf(const <ContentsEntry>[]));

      expectBookmarksOnly(tester);
      expect(find.text('No bookmarks yet'), findsOneWidget);
    });

    testWidgets('a contents() that throws shows only Bookmarks', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        adapter: _TocAdapter(() async => throw StateError('no outline')),
      );

      expectBookmarksOnly(tester);
    });

    testWidgets('a contents() that throws at once shows only Bookmarks', (
      WidgetTester tester,
    ) async {
      await _open(
        tester,
        adapter: _TocAdapter(() => throw StateError('no outline')),
      );

      expectBookmarksOnly(tester);
    });

    testWidgets('a bookmark opens and closes the sheet', (
      WidgetTester tester,
    ) async {
      final _TocAdapter adapter = _adapterOf(const <ContentsEntry>[]);
      await _open(
        tester,
        adapter: adapter,
        store: FakeBookmarkStore(<Bookmark>[
          _mark(1, title: 'Seven', position: _pageAt(7, 20)),
        ]),
      );

      await tester.tap(find.text('Seven'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(adapter.goToCalls, <ReadingPosition>[_pageAt(7, 20)]);
    });

    testWidgets('a failed delete shows its SnackBar above the sheet', (
      WidgetTester tester,
    ) async {
      final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
        _mark(1, title: 'Seven', position: _pageAt(7, 20)),
      ])..failRemove = true;
      await _open(
        tester,
        adapter: _adapterOf(const <ContentsEntry>[]),
        store: store,
      );

      await tester.tap(find.byTooltip('Bookmark options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text("The bookmark couldn't be deleted."), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(SnackBar),
        ),
        findsOneWidget,
      );
    });
  });
}
