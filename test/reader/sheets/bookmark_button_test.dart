import 'dart:async';

import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmark_button.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmarks_tab.dart';
import 'package:arcana_ebook_reader/reader/shell/reader_scaffold.dart'
    show ReaderSlotBuilder;
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../shell/fake_reader_adapter.dart';

ReaderProgress _at(int n, {String? chapter}) {
  return ReaderProgress(
    position: ReadingPosition.epub(
      cfi: 'cfi-$n',
      href: 'ch1.html',
      progression: 0.1,
      totalProgression: 0.1 * n,
    ),
    chapterTitle: chapter,
  );
}

/// An in-memory store with failures a test can switch on.
class FakeBookmarkStore extends BookmarkStore {
  final List<Bookmark> items = <Bookmark>[];
  final List<String> titles = <String>[];
  int _nextId = 1;
  bool failAt = false;
  bool failAdd = false;
  bool failRemove = false;
  int atCalls = 0;
  int addCalls = 0;

  /// While set, [at] waits for it, and then gives [atResult] if there is one.
  Completer<void>? atGate;

  /// Tells the listeners, as a store does after a change made elsewhere.
  void changed() => notifyListeners();

  /// While set, [add] waits for it.
  Completer<void>? addGate;

  @override
  Future<DbResult<List<Bookmark>>> list() async {
    return DbOk<List<Bookmark>>(List<Bookmark>.of(items));
  }

  @override
  Future<DbResult<Bookmark?>> at(ReadingPosition position) async {
    atCalls++;
    final Bookmark? found = _find(position);
    await atGate?.future;
    if (failAt) return const DbFailure<Bookmark?>(DbFailureReason.unknown);
    return DbOk<Bookmark?>(found);
  }

  Bookmark? _find(ReadingPosition position) {
    for (final Bookmark b in items) {
      final ReadingPosition? place = ReadingPosition.decode(b.locator);
      if (place != null && place.samePlace(position)) return b;
    }
    return null;
  }

  @override
  Future<DbResult<int>> add(
    ReadingPosition position, {
    required String title,
  }) async {
    addCalls++;
    await addGate?.future;
    if (failAdd) return const DbFailure<int>(DbFailureReason.unknown);
    final int id = _nextId++;
    titles.add(title);
    items.add(
      Bookmark(
        id: id,
        bookId: 'book',
        title: title,
        locator: position.encode(),
        createdAt: DateTime(2026, 12, 5),
      ),
    );
    notifyListeners();
    return DbOk<int>(id);
  }

  @override
  Future<DbResult<void>> remove(int id) async {
    if (failRemove) return const DbFailure<void>(DbFailureReason.unknown);
    items.removeWhere((Bookmark b) => b.id == id);
    notifyListeners();
    return const DbOk<void>(null);
  }
}

Widget _app(FakeBookmarkStore store, ReaderProgress? progress) {
  return MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Scaffold(
      appBar: AppBar(
        actions: <Widget>[BookmarkButton(store: store, progress: progress)],
      ),
    ),
  );
}

IconData _icon(WidgetTester tester) {
  return tester.widget<Icon>(find.byType(Icon)).icon!;
}

void main() {
  testWidgets('is disabled while there is no position', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store, null));
    await tester.pumpAndSettle();

    final IconButton button = tester.widget<IconButton>(
      find.byType(IconButton),
    );
    expect(button.onPressed, isNull);
    expect(_icon(tester), Icons.bookmark_border);
    expect(store.atCalls, 0);
  });

  testWidgets('shows the outline icon when the place is not bookmarked', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    expect(_icon(tester), Icons.bookmark_border);
    expect(find.byTooltip('Add bookmark'), findsOneWidget);
  });

  testWidgets('shows the filled icon when the place is bookmarked', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await store.add(_at(1).position, title: 'Chapter 1');
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    expect(_icon(tester), Icons.bookmark);
    expect(find.byTooltip('Remove bookmark'), findsOneWidget);
  });

  testWidgets('a tap adds a bookmark with the chapter title and fills', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store, _at(1, chapter: 'Chapter 1')));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();

    expect(store.titles, <String>['Chapter 1']);
    expect(store.items, hasLength(1));
    expect(_icon(tester), Icons.bookmark);
  });

  testWidgets('a tap with no chapter title stores an empty title', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();

    expect(store.titles, <String>['']);
  });

  testWidgets('a second tap removes the bookmark', (WidgetTester tester) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();

    expect(store.items, isEmpty);
    expect(_icon(tester), Icons.bookmark_border);
  });

  testWidgets('a delete elsewhere flips the icon back', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await store.add(_at(1).position, title: 'Chapter 1');
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();
    expect(_icon(tester), Icons.bookmark);

    await store.remove(store.items.single.id);
    await tester.pumpAndSettle();

    expect(_icon(tester), Icons.bookmark_border);
  });

  testWidgets('an add elsewhere fills the icon', (WidgetTester tester) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    await store.add(_at(1).position, title: '');
    await tester.pumpAndSettle();

    expect(_icon(tester), Icons.bookmark);
  });

  testWidgets('asks again when the position moves to another place', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await store.add(_at(1).position, title: 'Chapter 1');
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();
    expect(_icon(tester), Icons.bookmark);
    final int calls = store.atCalls;

    await tester.pumpWidget(_app(store, _at(2)));
    await tester.pumpAndSettle();

    expect(store.atCalls, calls + 1);
    expect(_icon(tester), Icons.bookmark_border);

    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();
    expect(_icon(tester), Icons.bookmark);
  });

  testWidgets(
    'does not ask again when only the progress within a place moves',
    (WidgetTester tester) async {
      final FakeBookmarkStore store = FakeBookmarkStore();
      await tester.pumpWidget(_app(store, _at(1, chapter: 'One')));
      await tester.pumpAndSettle();
      final int calls = store.atCalls;

      await tester.pumpWidget(_app(store, _at(1, chapter: 'Renamed')));
      await tester.pumpAndSettle();

      expect(store.atCalls, calls);
    },
  );

  testWidgets('a position arriving after none enables it and asks', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await store.add(_at(1).position, title: 'Chapter 1');
    await tester.pumpWidget(_app(store, null));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNotNull,
    );
    expect(_icon(tester), Icons.bookmark);
  });

  testWidgets('an older query finishing late does not win', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await store.add(_at(1).position, title: 'Chapter 1');
    store.atGate = Completer<void>();
    // The first query, for the bookmarked place, is held.
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pump();

    // The reader moves on, and the second query is held too.
    final Completer<void> first = store.atGate!;
    store.atGate = Completer<void>();
    await tester.pumpWidget(_app(store, _at(2)));
    await tester.pump();

    // The newer query finishes first, then the older one.
    store.atGate!.complete();
    await tester.pumpAndSettle();
    expect(_icon(tester), Icons.bookmark_border);
    first.complete();
    await tester.pumpAndSettle();

    expect(_icon(tester), Icons.bookmark_border);
  });

  testWidgets('a failed add says so and leaves the outline icon', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore()..failAdd = true;
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();

    expect(find.text("The bookmark couldn't be saved."), findsOneWidget);
    expect(_icon(tester), Icons.bookmark_border);
  });

  testWidgets('a failed remove says so and keeps the filled icon', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await store.add(_at(1).position, title: 'Chapter 1');
    store.failRemove = true;
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();

    expect(find.text("The bookmark couldn't be removed."), findsOneWidget);
    expect(_icon(tester), Icons.bookmark);
  });

  testWidgets('a failed lookup shows the outline icon and no SnackBar', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await store.add(_at(1).position, title: 'Chapter 1');
    store.failAt = true;
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    expect(_icon(tester), Icons.bookmark_border);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('ignores a tap while a write is in flight', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore()
      ..addGate = Completer<void>();
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pump();
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    expect(store.addCalls, 1);

    store.addGate!.complete();
    await tester.pumpAndSettle();

    expect(store.items, hasLength(1));
    expect(_icon(tester), Icons.bookmark);
  });

  testWidgets('stops listening to the store when it is removed', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    await tester.pumpWidget(_app(store, _at(1)));
    await tester.pumpAndSettle();
    final int calls = store.atCalls;

    await tester.pumpWidget(const SizedBox.shrink());
    store.changed();
    await tester.pump();

    expect(store.atCalls, calls);
  });

  testWidgets('bookmarkSlotFor builds the button for the scaffold', (
    WidgetTester tester,
  ) async {
    final FakeBookmarkStore store = FakeBookmarkStore();
    final ReaderSlotBuilder slot = bookmarkSlotFor(store);
    final FakeReaderAdapter adapter = FakeReaderAdapter();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => slot(context, adapter, _at(1)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BookmarkButton), findsOneWidget);
    final BookmarkButton button = tester.widget<BookmarkButton>(
      find.byType(BookmarkButton),
    );
    expect(button.store, same(store));
    expect(button.progress?.position, _at(1).position);
  });
}
