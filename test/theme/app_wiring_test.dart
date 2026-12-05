import 'package:arcana_ebook_reader/main.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// A 48 px status bar. The test view runs at 1x, because the framework looks
/// for the status bar style at half the physical padding, and the test render
/// tree is not scaled by the device pixel ratio the way a device's is. At 1x
/// that point (24) is above the AppBar (48), as it is on a device.
const FakeViewPadding _statusBar = FakeViewPadding(top: 48);

Future<void> _pumpApp(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(
    ArcanaEbookReader(home: home, navigatorKey: GlobalKey<NavigatorState>()),
  );
  await tester.pumpAndSettle();
}

/// Puts [icons] in effect, so a later read can only see a style the app set.
Future<void> _seedStatusBar(WidgetTester tester, Brightness icons) async {
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(statusBarIconBrightness: icons),
  );
  await tester.pump();
  expect(SystemChrome.latestStyle?.statusBarIconBrightness, icons);
}

void main() {
  group('ArcanaEbookReader theme wiring', () {
    testWidgets('follows the system brightness without a restart', (
      WidgetTester tester,
    ) async {
      late BuildContext probe;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      await _pumpApp(
        tester,
        Builder(
          builder: (BuildContext context) {
            probe = context;
            return const SizedBox.shrink();
          },
        ),
      );

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.system,
      );
      expect(Theme.of(probe).colorScheme.brightness, Brightness.dark);

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();

      expect(Theme.of(probe).colorScheme.brightness, Brightness.light);
    });

    testWidgets('applies a changed appearance at once (R4)', (
      WidgetTester tester,
    ) async {
      late BuildContext probe;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final ValueNotifier<ThemeMode> mode = ValueNotifier<ThemeMode>(
        ThemeMode.system,
      );
      addTearDown(mode.dispose);

      await tester.pumpWidget(
        ArcanaEbookReader(
          navigatorKey: GlobalKey<NavigatorState>(),
          themeMode: mode,
          home: Builder(
            builder: (BuildContext context) {
              probe = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(Theme.of(probe).colorScheme.brightness, Brightness.light);

      mode.value = ThemeMode.dark;
      await tester.pumpAndSettle();

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(Theme.of(probe).colorScheme.brightness, Brightness.dark);

      mode.value = ThemeMode.light;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();

      expect(Theme.of(probe).colorScheme.brightness, Brightness.light);
    });

    testWidgets('opens on a saved Dark after a restart (R4)', (
      WidgetTester tester,
    ) async {
      late BuildContext probe;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();

      final AppPrefs? first = await tester.runAsync(AppPrefs.load);
      await tester.runAsync(() => first!.setThemeMode(ThemeMode.dark));
      // A second load reads what the first one saved, as a restart does.
      final AppPrefs? second = await tester.runAsync(AppPrefs.load);

      await tester.pumpWidget(
        ArcanaEbookReader(
          navigatorKey: GlobalKey<NavigatorState>(),
          themeMode: second!.themeModeListenable,
          home: Builder(
            builder: (BuildContext context) {
              probe = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(second.themeMode, ThemeMode.dark);
      expect(Theme.of(probe).colorScheme.brightness, Brightness.dark);
    });

    testWidgets('paints the surface behind the routes', (
      WidgetTester tester,
    ) async {
      late BuildContext probe;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      await _pumpApp(
        tester,
        Builder(
          builder: (BuildContext context) {
            probe = context;
            return const SizedBox.shrink();
          },
        ),
      );

      final ColoredBox backdrop = tester.widget<ColoredBox>(
        find
            .ancestor(
              of: find.byType(Navigator),
              matching: find.byType(ColoredBox),
            )
            .first,
      );
      expect(backdrop.color, Theme.of(probe).colorScheme.surface);
    });

    testWidgets(
      'sets the status bar icons by theme under a SafeArea, as Home and '
      'Library do',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = _statusBar;
        tester.view.viewPadding = _statusBar;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

        final Widget homeShape = SafeArea(
          child: Scaffold(appBar: AppBar(title: const Text('x'))),
        );
        // Each read starts from the opposite icons, so a style the app never
        // sets cannot pass. MaterialApp also sets SystemUiOverlayStyle.light
        // or .dark by brightness, with a black navigation bar; only the root
        // region turns that into the theme's own style, so the read compares
        // the whole style.
        await _seedStatusBar(tester, Brightness.dark);
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        await _pumpApp(tester, homeShape);
        expect(
          SystemChrome.latestStyle,
          buildTheme(Brightness.dark).appBarTheme.systemOverlayStyle,
          reason: 'dark theme: light icons on a dark surface',
        );
        expect(
          SystemChrome.latestStyle?.statusBarIconBrightness,
          Brightness.light,
        );

        await _seedStatusBar(tester, Brightness.light);
        tester.platformDispatcher.platformBrightnessTestValue =
            Brightness.light;
        await tester.pumpAndSettle();
        expect(
          SystemChrome.latestStyle,
          buildTheme(Brightness.light).appBarTheme.systemOverlayStyle,
          reason: 'light theme: dark icons on a light surface',
        );
        expect(
          SystemChrome.latestStyle?.statusBarIconBrightness,
          Brightness.dark,
        );
      },
    );
  });
}
