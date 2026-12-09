import 'dart:async';

import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmarks_tab.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const ReadingPosition _chapterTwo = ReadingPosition.epub(
  cfi: 'cfi-2',
  href: 'ch2.html',
  progression: 0.2,
  totalProgression: 0.42,
);

const ReadingPosition _page = ReadingPosition.page(
  page: 3,
  pageCount: 10,
  totalProgression: 0.3,
);

Bookmark _mark(
  int id, {
  String title = '',
  ReadingPosition position = _chapterTwo,
  DateTime? createdAt,
  String? locator,
}) {
  return Bookmark(
    id: id,
    bookId: 'book',
    title: title,
    locator: locator ?? position.encode(),
    createdAt: createdAt ?? DateTime(2026, 12, 5),
  );
}

/// An in-memory store with failures a test can switch on.
class FakeBookmarkStore extends BookmarkStore {
  FakeBookmarkStore([List<Bookmark> items = const <Bookmark>[]])
    : items = List<Bookmark>.of(items);

  List<Bookmark> items;
  bool failList = false;
  bool failRemove = false;
  int listCalls = 0;

  /// Tells the listeners, as a store does after a change made elsewhere.
  void changed() => notifyListeners();

  /// While set, [list] waits for it.
  Completer<void>? gate;

  @override
  Future<DbResult<List<Bookmark>>> list() async {
    listCalls++;
    await gate?.future;
    if (failList) {
      return const DbFailure<List<Bookmark>>(DbFailureReason.unknown);
    }
    return DbOk<List<Bookmark>>(List<Bookmark>.of(items));
  }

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

Widget _app(FakeBookmarkStore store, {ValueChanged<ReadingPosition>? onOpen}) {
  return MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Scaffold(
      body: BookmarksTab(store: store, onOpen: onOpen ?? (_) {}),
    ),
  );
}

void main() {
  testWidgets('shows the empty state', (WidgetTester tester) async {
    await tester.pumpWidget(_app(FakeBookmarkStore()));
    await tester.pumpAndSettle();

    expect(find.text('No bookmarks yet'), findsOneWidget);
    expect(
      find.text('Tap the bookmark button at the top of the page to add one.'),
      findsOneWidget,
    );
  });

  testWidgets('shows an indicator while it loads, then the list', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
    ])..gate = Completer<void>();
    await tester.pumpWidget(_app(store));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Chapter 2'), findsNothing);

    store.gate!.complete();
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Chapter 2'), findsOneWidget);
  });

  testWidgets('shows a plain message and Retry when the load fails', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
    ])..failList = true;
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    expect(find.text("Bookmarks couldn't be loaded."), findsOneWidget);
    expect(find.text('No bookmarks yet'), findsNothing);

    store.failList = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text("Bookmarks couldn't be loaded."), findsNothing);
    expect(find.text('Chapter 2'), findsOneWidget);
  });

  testWidgets('Retry shows the indicator while it loads again', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore()..failList = true;
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    store.gate = Completer<void>();
    await tester.tap(find.text('Retry'));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    store.gate!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a row shows its heading and its details', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
      _mark(2, position: _page),
      _mark(3, title: 'Prologue', position: _page),
    ]);
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    expect(find.text('Chapter 2'), findsOneWidget);
    expect(find.text('42% · 5 Dec 2026'), findsOneWidget);
    expect(find.text('Page 3 of 10'), findsOneWidget);
    expect(find.text('30% · 5 Dec 2026'), findsOneWidget);
    expect(find.text('Prologue'), findsOneWidget);
    expect(find.text('Page 3 of 10 · 30% · 5 Dec 2026'), findsOneWidget);
  });

  testWidgets('a tap opens the bookmark at its decoded position', (
    WidgetTester tester,
  ) async {
    final List<ReadingPosition> opened = <ReadingPosition>[];
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
    ]);
    await tester.pumpWidget(_app(store, onOpen: opened.add));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Chapter 2'));

    expect(opened, <ReadingPosition>[_chapterTwo]);
  });

  testWidgets('a row whose locator does not decode is not opened', (
    WidgetTester tester,
  ) async {
    final List<ReadingPosition> opened = <ReadingPosition>[];
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Broken', locator: 'garbage'),
    ]);
    await tester.pumpWidget(_app(store, onOpen: opened.add));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Broken'));

    expect(opened, isEmpty);
  });

  testWidgets('a swipe deletes the bookmark', (WidgetTester tester) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
      _mark(2, title: 'Chapter 5'),
    ]);
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    await tester.drag(find.text('Chapter 2'), const Offset(-800, 0));
    await tester.pumpAndSettle();

    expect(store.items.map((Bookmark b) => b.id), <int>[2]);
    expect(find.text('Chapter 2'), findsNothing);
    expect(find.text('Chapter 5'), findsOneWidget);
  });

  testWidgets('a swipe to the right deletes it too', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
    ]);
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    await tester.drag(find.text('Chapter 2'), const Offset(800, 0));
    await tester.pumpAndSettle();

    expect(store.items, isEmpty);
    expect(find.text('No bookmarks yet'), findsOneWidget);
  });

  testWidgets('the row menu deletes the bookmark', (WidgetTester tester) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
    ]);
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Bookmark options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(store.items, isEmpty);
    expect(find.text('Chapter 2'), findsNothing);
    expect(find.text('No bookmarks yet'), findsOneWidget);
  });

  testWidgets('a failed menu delete says so and keeps the row', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
    ])..failRemove = true;
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Bookmark options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text("The bookmark couldn't be deleted."), findsOneWidget);
    expect(find.text('Chapter 2'), findsOneWidget);
  });

  testWidgets('a failed swipe delete says so and the row comes back', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
    ])..failRemove = true;
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    await tester.drag(find.text('Chapter 2'), const Offset(-800, 0));
    await tester.pumpAndSettle();

    expect(find.text("The bookmark couldn't be deleted."), findsOneWidget);
    expect(find.text('Chapter 2'), findsOneWidget);
    expect(store.items, hasLength(1));
  });

  testWidgets('reloads when the store notifies', (WidgetTester tester) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();
    expect(find.text('No bookmarks yet'), findsOneWidget);

    store.items = <Bookmark>[_mark(1, title: 'Chapter 2')];
    store.changed();
    await tester.pumpAndSettle();

    expect(find.text('No bookmarks yet'), findsNothing);
    expect(find.text('Chapter 2'), findsOneWidget);
  });

  testWidgets('keeps the list on screen while it reloads', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore(<Bookmark>[
      _mark(1, title: 'Chapter 2'),
    ]);
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();

    store.gate = Completer<void>();
    store.changed();
    await tester.pump();

    expect(find.text('Chapter 2'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    store.gate!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('stops listening to the store when it is removed', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();
    final int calls = store.listCalls;

    await tester.pumpWidget(const SizedBox.shrink());
    store.changed();
    await tester.pump();

    expect(store.listCalls, calls);
  });
}
