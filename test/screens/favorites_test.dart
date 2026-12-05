import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/screens/favorites.dart';
import 'package:arcana_ebook_reader/screens/library.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/book_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../widgets/test_books.dart';
import 'fake_bookstore.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('Library on the Favorites filter lists only the favorites', (
    WidgetTester tester,
  ) async {
    final FakeBookstore store = FakeBookstore();
    store.seed(<Book>[
      testBook(id: 'a', title: 'Kept', favorite: 1),
      testBook(id: 'b', title: 'Passed over'),
    ]);
    final AppPrefs prefs = (await tester.runAsync(AppPrefs.load))!;

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Library(
          initialFilter: LibraryFilter.favorites,
          store: store,
          prefs: prefs,
          openBook: (Book _) async {},
          importBooks: () async {},
        ),
      ),
    );
    await tester.pump();

    final List<String> titles = tester
        .widgetList<BookCard>(find.byType(BookCard))
        .map((BookCard card) => card.book.title)
        .toList();
    expect(titles, <String>['Kept']);
  });

  testWidgets('FavoritesScreen is the Library opened on Favorites', (
    WidgetTester tester,
  ) async {
    // The screen has no seams of its own, so its build is read directly. It
    // needs only a context, which a bare Builder gives.
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (BuildContext built) {
          context = built;
          return const SizedBox();
        },
      ),
    );

    final Widget built = const FavoritesScreen().build(context);

    expect(built, isA<Library>());
    expect((built as Library).initialFilter, LibraryFilter.favorites);
  });
}
