import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/screens/about.dart';
import 'package:arcana_ebook_reader/screens/app_shell.dart';
import 'package:arcana_ebook_reader/screens/home.dart';
import 'package:arcana_ebook_reader/screens/library.dart';
import 'package:arcana_ebook_reader/screens/settings.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../widgets/test_books.dart';
import 'fake_bookstore.dart';

/// What the platform channel was told, in order.
class _Platform {
  final List<String> methods = <String>[];
  final List<Object?> handlesBack = <Object?>[];

  int get pops =>
      methods.where((String m) => m == 'SystemNavigator.pop').length;

  Future<Object?> handle(MethodCall call) async {
    methods.add(call.method);
    if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
      handlesBack.add(call.arguments);
    }
    return null;
  }
}

final List<Book> _books = <Book>[
  testBook(id: 'a', title: 'Alpha'),
  testBook(id: 'b', title: 'Bravo'),
];

/// Pumps the shell on a 360 x 800 dp screen, the size the app is locked to.
Future<_Platform> _open(
  WidgetTester tester, {
  List<Book> books = const <Book>[],
  double textScale = 1.0,
}) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final AppPrefs? prefs = await tester.runAsync(AppPrefs.load);
  final FakeBookstore store = FakeBookstore()..seed(books);
  final _Platform platform = _Platform();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    platform.handle,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );

  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  // WidgetsApp reports back handling only once the app is resumed.
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (BuildContext context, Widget? child) {
        return MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
      },
      home: AppShell(
        store: store,
        prefs: prefs,
        openBook: (Book book) async {},
        importBooks: () async {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  return platform;
}

int _selected(WidgetTester tester) {
  return tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
}

Future<void> _goTo(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

/// [text] in an app bar.
Finder _title(String text) {
  return find.descendant(of: find.byType(AppBar), matching: find.text(text));
}

void main() {
  group('navigation (R1)', () {
    testWidgets('shows three labelled destinations on Home', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      final NavigationBar bar = tester.widget<NavigationBar>(
        find.byType(NavigationBar),
      );
      expect(bar.destinations, hasLength(3));
      expect(bar.labelBehavior, NavigationDestinationLabelBehavior.alwaysShow);
      for (final String label in <String>['Home', 'Library', 'Settings']) {
        expect(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
      expect(_selected(tester), 0);
      expect(_title('Arcana'), findsOneWidget);
    });

    testWidgets('uses an outlined icon, and a filled one when selected', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      final List<NavigationDestination> destinations = tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .destinations
          .cast<NavigationDestination>();
      expect((destinations[0].icon as Icon).icon, Icons.home_outlined);
      expect((destinations[0].selectedIcon! as Icon).icon, Icons.home);
      expect((destinations[1].icon as Icon).icon, Icons.local_library_outlined);
      expect((destinations[1].selectedIcon! as Icon).icon, Icons.local_library);
      expect((destinations[2].icon as Icon).icon, Icons.settings_outlined);
      expect((destinations[2].selectedIcon! as Icon).icon, Icons.settings);

      // Only the selected destination shows its filled icon.
      expect(find.byIcon(Icons.home), findsOneWidget);
      expect(find.byIcon(Icons.home_outlined), findsNothing);
      expect(find.byIcon(Icons.local_library_outlined), findsOneWidget);
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    });

    testWidgets('each destination shows its tab', (WidgetTester tester) async {
      await _open(tester);

      await _goTo(tester, 'Library');
      expect(_selected(tester), 1);
      expect(_title('Library'), findsOneWidget);
      expect(find.byIcon(Icons.local_library), findsOneWidget);

      await _goTo(tester, 'Settings');
      expect(_selected(tester), 2);
      expect(_title('Settings'), findsOneWidget);

      await _goTo(tester, 'Home');
      expect(_selected(tester), 0);
      expect(_title('Arcana'), findsOneWidget);
    });

    testWidgets('keeps the other tabs built', (WidgetTester tester) async {
      await _open(tester);

      expect(find.byType(Home, skipOffstage: false), findsOneWidget);
      expect(find.byType(Library, skipOffstage: false), findsOneWidget);
      expect(find.byType(SettingsScreen, skipOffstage: false), findsOneWidget);
    });
  });

  group('back (R1)', () {
    testWidgets('on Library returns to Home and does not leave the app', (
      WidgetTester tester,
    ) async {
      final _Platform platform = await _open(tester);
      await _goTo(tester, 'Library');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(_selected(tester), 0);
      expect(_title('Arcana'), findsOneWidget);
      expect(platform.pops, 0);
    });

    testWidgets('on Settings returns to Home and does not leave the app', (
      WidgetTester tester,
    ) async {
      final _Platform platform = await _open(tester);
      await _goTo(tester, 'Settings');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(_selected(tester), 0);
      expect(platform.pops, 0);
    });

    testWidgets('on Home leaves the app', (WidgetTester tester) async {
      final _Platform platform = await _open(tester);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(platform.pops, 1);
      expect(_selected(tester), 0);
    });

    testWidgets('tells the system the framework handles back off Home', (
      WidgetTester tester,
    ) async {
      final _Platform platform = await _open(tester);
      expect(platform.handlesBack, isNotEmpty);
      expect(platform.handlesBack.last, false);

      await _goTo(tester, 'Library');
      expect(platform.handlesBack.last, true);

      await _goTo(tester, 'Settings');
      expect(platform.handlesBack.last, true);

      await _goTo(tester, 'Home');
      expect(platform.handlesBack.last, false);
    });
  });

  group('search (R3)', () {
    testWidgets('the Search action shows Library with its field focused', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _books);

      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();

      expect(_selected(tester), 1);
      expect(_title('Library'), findsOneWidget);
      final Finder field = find.descendant(
        of: find.byType(SearchBar),
        matching: find.byType(EditableText),
      );
      expect(field, findsOneWidget);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    });

    testWidgets('Home has no Search action without books', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      expect(find.byTooltip('Search'), findsNothing);
    });
  });

  group('routes over the shell (A1)', () {
    testWidgets('About opens and pops with both buttons built', (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _books);
      expect(
        find.byType(FloatingActionButton, skipOffstage: false),
        findsNWidgets(2),
      );

      await _goTo(tester, 'Settings');
      await tester.tap(find.text('About Arcana'));
      await tester.pumpAndSettle();

      expect(find.byType(AboutScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byType(AboutScreen), findsNothing);
      expect(tester.takeException(), isNull);
      expect(_selected(tester), 2);
    });
  });

  group('SnackBars (A6)', () {
    testWidgets("a SnackBar from Home lands in Home's Scaffold", (
      WidgetTester tester,
    ) async {
      await _open(tester, books: _books);

      final BuildContext inHome = tester.element(find.byType(AppBar).first);
      ScaffoldMessenger.of(inHome)
          .showSnackBar(const SnackBar(content: Text('Saved')));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byType(Home), matching: find.byType(SnackBar)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(Library, skipOffstage: false),
          matching: find.byType(SnackBar, skipOffstage: false),
        ),
        findsNothing,
      );
    });
  });

  group('2x text and targets', () {
    for (final String tab in <String>['Home', 'Library', 'Settings']) {
      testWidgets('$tab fits at 2x', (WidgetTester tester) async {
        await _open(tester, books: _books, textScale: 2.0);
        await _goTo(tester, tab);

        expect(tester.takeException(), isNull);
      });

      testWidgets('$tab meets the tap target guidelines with books', (
        WidgetTester tester,
      ) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        await _open(tester, books: _books);
        await _goTo(tester, tab);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }
  });
}
