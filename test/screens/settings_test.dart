import 'package:arcana_ebook_reader/screens/about.dart';
import 'package:arcana_ebook_reader/screens/settings.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Future<AppPrefs> _loadPrefs(WidgetTester tester) async {
  final AppPrefs? prefs = await tester.runAsync(AppPrefs.load);
  return prefs!;
}

/// Pumps Settings on a 360 x 800 dp screen. The app follows
/// [AppPrefs.themeModeListenable], as the real app will.
Future<AppPrefs> _open(
  WidgetTester tester, {
  AppPrefs? prefs,
  double textScale = 1.0,
}) async {
  final AppPrefs saved = prefs ?? await _loadPrefs(tester);

  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ValueListenableBuilder<ThemeMode>(
      valueListenable: saved.themeModeListenable,
      builder: (BuildContext context, ThemeMode mode, Widget? _) {
        return MaterialApp(
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: mode,
          builder: (BuildContext context, Widget? child) {
            return MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            );
          },
          home: SettingsScreen(prefs: saved),
        );
      },
    ),
  );
  await tester.pump();
  return saved;
}

ThemeMode _selected(WidgetTester tester) {
  return tester
      .widget<RadioGroup<ThemeMode>>(find.byType(RadioGroup<ThemeMode>))
      .groupValue!;
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('appearance (R4)', () {
    testWidgets('offers System, Light and Dark, on System by default', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      expect(find.text('Appearance'), findsOneWidget);
      expect(find.byType(RadioListTile<ThemeMode>), findsNWidgets(3));
      expect(find.text('System'), findsOneWidget);
      expect(find.text('Light'), findsOneWidget);
      expect(find.text('Dark'), findsOneWidget);
      expect(_selected(tester), ThemeMode.system);
    });

    testWidgets('opens on the saved mode', (WidgetTester tester) async {
      final AppPrefs saved = await _loadPrefs(tester);
      await tester.runAsync(() => saved.setThemeMode(ThemeMode.light));
      final AppPrefs prefs = await _loadPrefs(tester);

      await _open(tester, prefs: prefs);

      expect(_selected(tester), ThemeMode.light);
    });

    testWidgets('picking Dark applies at once and persists', (
      WidgetTester tester,
    ) async {
      final AppPrefs prefs = await _open(tester);
      final Finder screen = find.byType(SettingsScreen);
      expect(Theme.of(tester.element(screen)).brightness, Brightness.light);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(_selected(tester), ThemeMode.dark);
      expect(Theme.of(tester.element(screen)).brightness, Brightness.dark);
      expect(prefs.themeMode, ThemeMode.dark);

      final AppPrefs reloaded = await _loadPrefs(tester);
      expect(reloaded.themeMode, ThemeMode.dark);
    });

    testWidgets('picking Light after Dark goes back to light', (
      WidgetTester tester,
    ) async {
      final AppPrefs prefs = await _open(tester);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();

      expect(_selected(tester), ThemeMode.light);
      expect(
        Theme.of(tester.element(find.byType(SettingsScreen))).brightness,
        Brightness.light,
      );
      expect(prefs.themeMode, ThemeMode.light);
    });

    testWidgets('says reading settings live in the reader', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      expect(
        find.text('Reading settings, such as text size, are in the reader.'),
        findsOneWidget,
      );
    });
  });

  group('About row (R4)', () {
    testWidgets('opens the About screen', (WidgetTester tester) async {
      await _open(tester);

      await tester.tap(find.text('About Arcana'));
      await tester.pumpAndSettle();

      expect(find.byType(AboutScreen), findsOneWidget);
      expect(find.text('About'), findsOneWidget);
    });

    testWidgets('the row has a trailing chevron', (WidgetTester tester) async {
      await _open(tester);

      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    });

    testWidgets('the root screen has no back button', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      expect(find.byType(BackButton), findsNothing);
    });
  });

  group('text sizes', () {
    testWidgets('titles are 16 dp or more and nothing is under 12 dp', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      final Map<String, double> sizes = <String, double>{};
      for (final RenderParagraph paragraph
          in tester.allRenderObjects.whereType<RenderParagraph>()) {
        final String text = paragraph.text.toPlainText();
        final double? size = paragraph.text.style?.fontSize;
        expect(size, isNotNull, reason: 'no size for "$text"');
        expect(size, greaterThanOrEqualTo(12), reason: '"$text" is too small');
        sizes[text] = size!;
      }
      expect(sizes['Settings'], greaterThanOrEqualTo(16));
      expect(sizes['Appearance'], greaterThanOrEqualTo(16));
      expect(sizes['System'], greaterThanOrEqualTo(14));
      expect(sizes['About Arcana'], greaterThanOrEqualTo(14));
      expect(
        sizes['Reading settings, such as text size, are in the reader.'],
        greaterThanOrEqualTo(14),
      );
    });
  });

  group('2x text', () {
    testWidgets('Settings fits', (WidgetTester tester) async {
      await _open(tester, textScale: 2.0);

      expect(tester.takeException(), isNull);

      await tester.drag(find.byType(ListView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('About Arcana'), findsOneWidget);
    });
  });

  group('targets and labels', () {
    testWidgets('meet the tap target guidelines', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await _open(tester);

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}
