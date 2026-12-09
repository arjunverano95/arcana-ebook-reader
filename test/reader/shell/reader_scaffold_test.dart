import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reader_scaffold.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings_sheet.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/error_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fake_reader_adapter.dart';

const String _title = 'Dune';
const Key _renderer = Key('fake-renderer');

/// A position in chapter 1, at CFI [n].
ReaderProgress _at(
  int n, {
  String? chapter,
  double? total,
  bool persist = true,
}) {
  return ReaderProgress(
    position: ReadingPosition.epub(
      cfi: 'cfi-$n',
      href: 'ch1.html',
      progression: 0.1,
      totalProgression: total,
    ),
    chapterTitle: chapter,
    persist: persist,
  );
}

/// A fixed-layout position on [page] of [count], with an optional book
/// percentage.
ReaderProgress _page(int page, int count, {double? total, String? chapter}) {
  return ReaderProgress(
    position: ReadingPosition.page(
      page: page,
      pageCount: count,
      totalProgression: total,
    ),
    chapterTitle: chapter,
  );
}

DisplayFeature _cutout(Rect bounds) {
  return DisplayFeature(
    bounds: bounds,
    type: DisplayFeatureType.cutout,
    state: DisplayFeatureState.unknown,
  );
}

ReaderScaffold _reader(
  FakeReaderAdapter adapter, {
  Future<void> Function(ReadingPosition)? save,
  Future<void> Function()? onRemove,
  ReaderSlotBuilder? contentsSlot,
  ReaderSlotBuilder? bookmarkSlot,
  AppPrefs? prefs,
}) {
  return ReaderScaffold(
    title: _title,
    adapter: adapter,
    savePosition: save ?? (ReadingPosition _) async {},
    onRemove: onRemove ?? () async {},
    contentsSlot: contentsSlot,
    bookmarkSlot: bookmarkSlot,
    prefs: prefs,
  );
}

/// An app with the real theme, and a MediaQuery whose padding and display
/// features the test sets.
Widget _app(
  Widget home, {
  GlobalKey<NavigatorState>? navigatorKey,
  EdgeInsets viewPadding = EdgeInsets.zero,
  List<DisplayFeature> features = const <DisplayFeature>[],
  TextScaler? textScaler,
}) {
  return MaterialApp(
    navigatorKey: navigatorKey,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    builder: (BuildContext context, Widget? child) {
      return MediaQuery(
        data: MediaQuery.of(context).copyWith(
          viewPadding: viewPadding,
          padding: viewPadding,
          displayFeatures: features,
          textScaler: textScaler,
        ),
        child: child!,
      );
    },
    home: home,
  );
}

/// Opens [adapter] in the scaffold and completes its ready.
Future<void> _open(
  WidgetTester tester,
  FakeReaderAdapter adapter, {
  Future<void> Function(ReadingPosition)? save,
  Future<void> Function()? onRemove,
  ReaderSlotBuilder? contentsSlot,
  ReaderSlotBuilder? bookmarkSlot,
  EdgeInsets viewPadding = EdgeInsets.zero,
  List<DisplayFeature> features = const <DisplayFeature>[],
  AppPrefs? prefs,
  TextScaler? textScaler,
}) async {
  await tester.pumpWidget(
    _app(
      _reader(
        adapter,
        save: save,
        onRemove: onRemove,
        contentsSlot: contentsSlot,
        bookmarkSlot: bookmarkSlot,
        prefs: prefs,
      ),
      viewPadding: viewPadding,
      features: features,
      textScaler: textScaler,
    ),
  );
  adapter.readyCompleter.complete();
  await tester.pumpAndSettle();
}

/// Unmounts the reader, so its timers don't outlive the test.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 2));
}

Future<void> _tapAndSettle(
  WidgetTester tester,
  FakeReaderAdapter adapter,
  double x,
) async {
  adapter.emitTap(x);
  await tester.pumpAndSettle();
}

/// Records the argument of each `SystemChrome.setEnabledSystemUIMode` call the
/// framework sends, as `SystemUiMode.<name>` (the mode's toString).
void _recordSystemUi(WidgetTester tester, List<String> modes) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (MethodCall call) async {
      if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
        modes.add(call.arguments as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

const ReaderCapabilities _allControls = ReaderCapabilities(
  controls: <ReaderControl>{
    ReaderControl.fontSize,
    ReaderControl.lineHeight,
    ReaderControl.margins,
    ReaderControl.typeface,
    ReaderControl.theme,
  },
  themeCoversPage: true,
);

FakeReaderAdapter _settingsAdapter() =>
    FakeReaderAdapter(capabilities: _allControls);

Finder get _settingsTooltip => find.byTooltip('Reading settings');

Color _topBarColor(WidgetTester tester) {
  return tester
      .widget<Material>(find.byKey(const Key('reader-top-bar')))
      .color!;
}

/// Shows the chrome, taps its settings button and waits for the sheet.
Future<void> _openSettingsSheet(
  WidgetTester tester,
  FakeReaderAdapter adapter,
) async {
  await _tapAndSettle(tester, adapter, 0.5);
  await tester.tap(_settingsTooltip);
  await tester.pumpAndSettle();
}

/// Closes the sheet by tapping its barrier, above the sheet.
Future<void> _closeSheet(WidgetTester tester) async {
  await tester.tapAt(const Offset(10, 10));
  await tester.pumpAndSettle();
}

Finder get _backTooltip => find.byTooltip('Back');

EdgeInsets _rendererPadding(WidgetTester tester) {
  final Finder padding = find
      .ancestor(of: find.byKey(_renderer), matching: find.byType(Padding))
      .first;
  return tester.widget<Padding>(padding).padding as EdgeInsets;
}

void main() {
  group('cutoutInsets', () {
    test('is zero with no features', () {
      expect(
        cutoutInsets(const Size(400, 800), const <DisplayFeature>[]),
        EdgeInsets.zero,
      );
    });

    test('uses a top punch-hole\'s depth for the top', () {
      final EdgeInsets insets = cutoutInsets(
        const Size(400, 800),
        <DisplayFeature>[_cutout(const Rect.fromLTRB(180, 0, 220, 40))],
      );
      expect(insets, const EdgeInsets.only(top: 40));
    });

    test('uses a bottom cutout\'s depth for the bottom', () {
      final EdgeInsets insets = cutoutInsets(
        const Size(400, 800),
        <DisplayFeature>[_cutout(const Rect.fromLTRB(180, 760, 220, 800))],
      );
      expect(insets, const EdgeInsets.only(bottom: 40));
    });

    test('uses a left cutout\'s depth for the left in landscape', () {
      final EdgeInsets insets = cutoutInsets(
        const Size(800, 400),
        <DisplayFeature>[_cutout(const Rect.fromLTRB(0, 180, 40, 220))],
      );
      expect(insets, const EdgeInsets.only(left: 40));
    });

    test('uses a right cutout\'s depth for the right', () {
      final EdgeInsets insets = cutoutInsets(
        const Size(800, 400),
        <DisplayFeature>[_cutout(const Rect.fromLTRB(760, 180, 800, 220))],
      );
      expect(insets, const EdgeInsets.only(right: 40));
    });

    test('takes the deepest cutout per side and ignores other features', () {
      final EdgeInsets insets = cutoutInsets(
        const Size(400, 800),
        <DisplayFeature>[
          _cutout(const Rect.fromLTRB(100, 0, 140, 30)),
          _cutout(const Rect.fromLTRB(260, 0, 300, 50)),
          const DisplayFeature(
            bounds: Rect.fromLTRB(0, 390, 400, 410),
            type: DisplayFeatureType.fold,
            state: DisplayFeatureState.postureFlat,
          ),
        ],
      );
      expect(insets, const EdgeInsets.only(top: 50));
    });
  });

  group('ReaderScaffold', () {
    testWidgets('AC2: a centre tap shows the chrome and a second hides it', (
      WidgetTester tester,
    ) async {
      final FakeReaderAdapter adapter = FakeReaderAdapter();
      await _open(tester, adapter);
      expect(_backTooltip, findsNothing);
      expect(find.text(_title), findsNothing);

      await _tapAndSettle(tester, adapter, 0.5);
      expect(_backTooltip, findsOneWidget);
      expect(find.text(_title), findsOneWidget);
      expect(adapter.nextCalls + adapter.previousCalls, 0);

      await _tapAndSettle(tester, adapter, 0.5);
      expect(_backTooltip, findsNothing);
      expect(find.text(_title), findsNothing);

      await _unmount(tester);
    });

    testWidgets('AC2: a right tap calls next once and hides the chrome', (
      WidgetTester tester,
    ) async {
      final FakeReaderAdapter adapter = FakeReaderAdapter();
      await _open(tester, adapter);
      await _tapAndSettle(tester, adapter, 0.5);
      expect(_backTooltip, findsOneWidget);

      await _tapAndSettle(tester, adapter, 0.9);

      expect(adapter.nextCalls, 1);
      expect(adapter.previousCalls, 0);
      expect(_backTooltip, findsNothing);

      await _unmount(tester);
    });

    testWidgets('AC2: a left tap calls previous once', (
      WidgetTester tester,
    ) async {
      final FakeReaderAdapter adapter = FakeReaderAdapter();
      await _open(tester, adapter);

      await _tapAndSettle(tester, adapter, 0.1);

      expect(adapter.previousCalls, 1);
      expect(adapter.nextCalls, 0);
      expect(_backTooltip, findsNothing);

      await _unmount(tester);
    });

    testWidgets('a progress at a different place hides the chrome, and one at '
        'the same place keeps it', (WidgetTester tester) async {
      final FakeReaderAdapter adapter = FakeReaderAdapter();
      await _open(tester, adapter);
      adapter.emitProgress(_at(1));
      await tester.pump();
      await _tapAndSettle(tester, adapter, 0.5);
      expect(_backTooltip, findsOneWidget);

      adapter.emitProgress(_at(1, total: 0.2));
      await tester.pumpAndSettle();
      expect(_backTooltip, findsOneWidget, reason: 'same place, kept');

      adapter.emitProgress(_at(2));
      await tester.pumpAndSettle();
      expect(_backTooltip, findsNothing, reason: 'a swipe to a new place');

      await _unmount(tester);
    });

    testWidgets('the first progress doesn\'t hide a visible chrome', (
      WidgetTester tester,
    ) async {
      final FakeReaderAdapter adapter = FakeReaderAdapter();
      await _open(tester, adapter);
      await _tapAndSettle(tester, adapter, 0.5);

      adapter.emitProgress(_at(1));
      await tester.pumpAndSettle();

      expect(_backTooltip, findsOneWidget);

      await _unmount(tester);
    });

    group('saving', () {
      testWidgets('AC4: 10 progress events 50 ms apart give 1 save, of the '
          'last position', (WidgetTester tester) async {
        final List<ReadingPosition> saved = <ReadingPosition>[];
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(
          tester,
          adapter,
          save: (ReadingPosition p) async => saved.add(p),
        );

        for (int i = 1; i <= 10; i++) {
          adapter.emitProgress(_at(i));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(saved, isEmpty, reason: 'still inside the debounce');

        await tester.pump(const Duration(seconds: 2));

        expect(saved, <ReadingPosition>[_at(10).position]);

        await _unmount(tester);
      });

      testWidgets('AC10: a pop flushes the pending position at once', (
        WidgetTester tester,
      ) async {
        final List<ReadingPosition> saved = <ReadingPosition>[];
        final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await tester.pumpWidget(
          _app(const Text('library'), navigatorKey: navigator),
        );
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (BuildContext context) => _reader(
              adapter,
              save: (ReadingPosition p) async => saved.add(p),
            ),
          ),
        );
        adapter.readyCompleter.complete();
        await tester.pumpAndSettle();

        adapter.emitProgress(_at(7));
        await tester.pump(const Duration(milliseconds: 100));
        expect(saved, isEmpty);

        navigator.currentState!.pop();
        await tester.pump(const Duration(milliseconds: 10));

        expect(saved, <ReadingPosition>[_at(7).position]);

        await tester.pumpAndSettle();
        expect(find.text('library'), findsOneWidget);
        expect(saved, hasLength(1));
      });

      testWidgets('AC4: an app pause flushes the pending position', (
        WidgetTester tester,
      ) async {
        final List<ReadingPosition> saved = <ReadingPosition>[];
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(
          tester,
          adapter,
          save: (ReadingPosition p) async => saved.add(p),
        );
        adapter.emitProgress(_at(3));
        await tester.pump(const Duration(milliseconds: 100));
        expect(saved, isEmpty);

        for (final AppLifecycleState state in <AppLifecycleState>[
          AppLifecycleState.resumed,
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump(const Duration(milliseconds: 10));

        expect(saved, <ReadingPosition>[_at(3).position]);

        // Back to resumed by the legal steps, for the listeners left in the
        // framework.
        for (final AppLifecycleState state in <AppLifecycleState>[
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await _unmount(tester);
      });

      testWidgets('removing the scaffold flushes the pending position and '
          'disposes the adapter', (WidgetTester tester) async {
        final List<ReadingPosition> saved = <ReadingPosition>[];
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(
          tester,
          adapter,
          save: (ReadingPosition p) async => saved.add(p),
        );
        adapter.emitProgress(_at(5));
        await tester.pump(const Duration(milliseconds: 100));
        expect(saved, isEmpty);
        expect(adapter.disposed, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 10));

        expect(adapter.disposed, isTrue);
        expect(saved, <ReadingPosition>[_at(5).position]);

        await tester.pump(const Duration(seconds: 3));
        expect(saved, hasLength(1));
      });

      testWidgets('a progress not to be saved is shown, and never saved after '
          'the debounce or at a flush; one to be saved is saved as before', (
        WidgetTester tester,
      ) async {
        final List<ReadingPosition> saved = <ReadingPosition>[];
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(
          tester,
          adapter,
          save: (ReadingPosition p) async => saved.add(p),
        );
        adapter.emitProgress(_at(1, total: 0.2));
        await tester.pump(const Duration(seconds: 2));
        expect(saved, <ReadingPosition>[_at(1, total: 0.2).position]);

        // The viewer moves to a page by itself: the footer follows it.
        adapter.emitProgress(_at(2, total: 0.35, persist: false));
        await tester.pump(const Duration(seconds: 2));
        await _tapAndSettle(tester, adapter, 0.5);
        expect(find.text('35%'), findsOneWidget);
        expect(saved, hasLength(1));

        // A page the reader turns to is pending when the viewer moves again,
        // then the scaffold goes, and flushes.
        adapter.emitProgress(_at(3, total: 0.4));
        adapter.emitProgress(_at(4, total: 0.1, persist: false));
        await tester.pump(const Duration(milliseconds: 100));
        expect(saved, hasLength(1));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 10));

        expect(saved, <ReadingPosition>[
          _at(1, total: 0.2).position,
          _at(3, total: 0.4).position,
        ]);
        await tester.pump(const Duration(seconds: 3));
        expect(saved, hasLength(2));
      });
    });

    group('footer', () {
      testWidgets('AC6: shows the chapter title and the percentage', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);
        adapter.emitProgress(_at(1, chapter: 'Chapter 3', total: 0.42));
        await tester.pump();

        await _tapAndSettle(tester, adapter, 0.5);

        expect(find.text('Chapter 3'), findsOneWidget);
        expect(find.text('42%'), findsOneWidget);

        await _unmount(tester);
      });

      testWidgets('AC6: with no totalProgression there is no percentage', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);
        adapter.emitProgress(_at(1, chapter: 'Chapter 3'));
        await tester.pump();

        await _tapAndSettle(tester, adapter, 0.5);

        expect(find.text('Chapter 3'), findsOneWidget);
        expect(find.textContaining('%'), findsNothing);

        await _unmount(tester);
      });

      testWidgets('with no chapter title only the percentage shows', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);
        adapter.emitProgress(_at(1, total: 0.5));
        await tester.pump();

        await _tapAndSettle(tester, adapter, 0.5);

        expect(find.text('50%'), findsOneWidget);
        expect(find.text('Chapter 3'), findsNothing);

        await _unmount(tester);
      });

      testWidgets('a page position shows "Page n of N" before the percentage', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);
        adapter.emitProgress(_page(12, 300, total: 0.04));
        await tester.pump();

        await _tapAndSettle(tester, adapter, 0.5);

        expect(find.text('Page 12 of 300'), findsOneWidget);
        expect(find.text('4%'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Page 12 of 300')).dx,
          lessThan(tester.getTopLeft(find.text('4%')).dx),
        );

        await _unmount(tester);
      });

      testWidgets('a page position with no totalProgression shows the page '
          'label alone', (WidgetTester tester) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);
        adapter.emitProgress(_page(3, 10));
        await tester.pump();

        await _tapAndSettle(tester, adapter, 0.5);

        expect(find.text('Page 3 of 10'), findsOneWidget);
        expect(find.textContaining('%'), findsNothing);

        await _unmount(tester);
      });

      testWidgets('an EPUB position shows no page label', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);
        adapter.emitProgress(_at(1, chapter: 'Chapter 3', total: 0.42));
        await tester.pump();

        await _tapAndSettle(tester, adapter, 0.5);

        expect(find.textContaining('Page '), findsNothing);
        expect(find.text('42%'), findsOneWidget);

        await _unmount(tester);
      });

      testWidgets('a page position with a chapter and a percentage fits at '
          '2x text on a 360 dp view', (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await tester.pumpWidget(
          _app(_reader(adapter), textScaler: TextScaler.linear(2.0)),
        );
        adapter.readyCompleter.complete();
        await tester.pumpAndSettle();
        adapter.emitProgress(
          _page(123, 456, total: 0.42, chapter: 'A very long chapter title'),
        );
        await tester.pump();

        await _tapAndSettle(tester, adapter, 0.5);

        expect(tester.takeException(), isNull);
        expect(find.text('Page 123 of 456'), findsOneWidget);

        await _unmount(tester);
      });
    });

    group('loading layer', () {
      testWidgets('AC8: shows the title and an indicator until ready', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await tester.pumpWidget(_app(_reader(adapter)));

        expect(find.text(_title), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.byKey(_renderer), findsOneWidget, reason: 'builds beneath');

        final ReaderPalette page = buildTheme(Brightness.light)
            .extension<ReaderPalettes>()!
            .paletteFor(ReaderThemeKind.light);
        final ColoredBox layer = tester.widget<ColoredBox>(
          find
              .ancestor(
                of: find.byType(CircularProgressIndicator),
                matching: find.byType(ColoredBox),
              )
              .first,
        );
        expect(layer.color, page.page);
        expect(tester.widget<Text>(find.text(_title)).style?.color, page.text);

        adapter.readyCompleter.complete();
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text(_title), findsNothing);
        expect(find.byKey(_renderer), findsOneWidget);

        await _unmount(tester);
      });
    });

    group('settings', () {
      testWidgets('applies the reader theme for the app brightness, and again '
          'when it changes', (WidgetTester tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final FakeReaderAdapter adapter = FakeReaderAdapter();

        await _open(tester, adapter);

        final ReaderPalettes palettes = const ReaderPalettes();
        expect(adapter.appliedSettings, <ReadingSettings>[
          ReadingSettings.forBrightness(Brightness.dark),
        ]);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          palettes.dark.page,
        );

        tester.platformDispatcher.platformBrightnessTestValue =
            Brightness.light;
        await tester.pumpAndSettle();

        expect(adapter.appliedSettings, <ReadingSettings>[
          ReadingSettings.forBrightness(Brightness.dark),
          ReadingSettings.forBrightness(Brightness.light),
        ]);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          palettes.light.page,
        );

        await _unmount(tester);
      });
    });

    group('reading settings sheet', () {
      setUp(() {
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
      });

      testWidgets('with no controls the chrome has no settings button', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);
        await _tapAndSettle(tester, adapter, 0.5);

        expect(find.byKey(const Key('reader-top-bar')), findsOneWidget);
        expect(_settingsTooltip, findsNothing);

        await _unmount(tester);
      });

      testWidgets('with controls the button opens the sheet and hides the '
          'chrome', (WidgetTester tester) async {
        final FakeReaderAdapter adapter = _settingsAdapter();
        await _open(tester, adapter);
        await _tapAndSettle(tester, adapter, 0.5);
        expect(_settingsTooltip, findsOneWidget);

        await tester.tap(_settingsTooltip);
        await tester.pumpAndSettle();

        expect(find.byType(ReadingSettingsSheet), findsOneWidget);
        expect(find.byKey(const Key('reader-top-bar')), findsNothing);
        expect(find.byKey(_renderer), findsOneWidget, reason: 'page stays');

        await _unmount(tester);
      });

      testWidgets('a fixed-layout adapter gets only the Theme row', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter(
          capabilities: const ReaderCapabilities(
            controls: <ReaderControl>{ReaderControl.theme},
            themeCoversPage: false,
          ),
        );
        await _open(tester, adapter);
        await _openSettingsSheet(tester, adapter);

        expect(find.text('Theme'), findsOneWidget);
        expect(find.text('Font size'), findsNothing);
        expect(find.text('Line spacing'), findsNothing);
        expect(find.text('Margins'), findsNothing);
        expect(find.text('Typeface'), findsNothing);

        await _unmount(tester);
      });

      testWidgets('A+ applies 20 to the adapter at once', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = _settingsAdapter();
        await _open(tester, adapter);
        await _openSettingsSheet(tester, adapter);

        await tester.tap(find.byTooltip('Larger text'));
        await tester.pumpAndSettle();

        expect(adapter.appliedSettings.last.fontSize, 20);

        await _unmount(tester);
      });

      group('the theme', () {
        for (final Brightness brightness in Brightness.values) {
          testWidgets('R4: follows a ${brightness.name} app until picked', (
            WidgetTester tester,
          ) async {
            tester.platformDispatcher.platformBrightnessTestValue = brightness;
            addTearDown(
              tester.platformDispatcher.clearPlatformBrightnessTestValue,
            );
            final FakeReaderAdapter adapter = _settingsAdapter();
            await _open(tester, adapter);

            final ReaderThemeKind expected = brightness == Brightness.dark
                ? ReaderThemeKind.dark
                : ReaderThemeKind.light;
            expect(adapter.appliedSettings.single.theme, expected);
            expect(adapter.appliedSettings.single.themeFollowsApp, isTrue);

            await _tapAndSettle(tester, adapter, 0.5);
            expect(
              _topBarColor(tester),
              readerPageTheme(expected).colorScheme.surfaceContainer,
              reason: 'the chrome follows the page theme',
            );

            await _unmount(tester);
          });
        }

        testWidgets('a pick sets the theme and stops following the app', (
          WidgetTester tester,
        ) async {
          final FakeReaderAdapter adapter = _settingsAdapter();
          await _open(tester, adapter);
          await _openSettingsSheet(tester, adapter);

          await tester.tap(find.byKey(const Key('theme-swatch-sepia')));
          await tester.pumpAndSettle();

          expect(adapter.appliedSettings.last.theme, ReaderThemeKind.sepia);
          expect(adapter.appliedSettings.last.themeFollowsApp, isFalse);
          expect(
            tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
            const ReaderPalettes().sepia.page,
          );

          await _unmount(tester);
        });

        testWidgets("the chrome's top bar takes the page theme after a pick", (
          WidgetTester tester,
        ) async {
          final FakeReaderAdapter adapter = _settingsAdapter();
          await _open(tester, adapter);
          await _openSettingsSheet(tester, adapter);
          await tester.tap(find.byKey(const Key('theme-swatch-sepia')));
          await tester.pumpAndSettle();
          await _closeSheet(tester);

          await _tapAndSettle(tester, adapter, 0.5);

          final ColorScheme sepia = readerPageTheme(ReaderThemeKind.sepia)
              .colorScheme;
          expect(_topBarColor(tester), sepia.surfaceContainer);
          expect(
            tester.widget<Text>(find.text(_title).last).style?.color,
            sepia.onSurface,
          );

          await _unmount(tester);
        });

        testWidgets('the sheet takes the page theme too', (
          WidgetTester tester,
        ) async {
          final FakeReaderAdapter adapter = _settingsAdapter();
          await _open(tester, adapter);
          await _openSettingsSheet(tester, adapter);
          await tester.tap(find.byKey(const Key('theme-swatch-sepia')));
          await tester.pumpAndSettle();

          expect(
            tester
                .widget<Material>(
                  find.byKey(const Key('reading-settings-sheet')),
                )
                .color,
            readerPageTheme(ReaderThemeKind.sepia).colorScheme.surfaceContainer,
          );

          await _unmount(tester);
        });

        testWidgets('the status-bar style follows the page brightness', (
          WidgetTester tester,
        ) async {
          final FakeReaderAdapter adapter = _settingsAdapter();
          await _open(tester, adapter);
          Brightness icons() => tester
              .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
                find
                    .descendant(
                      of: find.byType(ReaderScaffold),
                      matching: find.byType(
                        AnnotatedRegion<SystemUiOverlayStyle>,
                      ),
                    )
                    .first,
              )
              .value
              .statusBarIconBrightness!;
          expect(icons(), Brightness.dark, reason: 'a light page');

          await _openSettingsSheet(tester, adapter);
          await tester.tap(find.byKey(const Key('theme-swatch-dark')));
          await tester.pumpAndSettle();

          expect(icons(), Brightness.light, reason: 'a dark page');

          await _unmount(tester);
        });

        testWidgets('a later app brightness change keeps a picked theme', (
          WidgetTester tester,
        ) async {
          final FakeReaderAdapter adapter = _settingsAdapter();
          await _open(tester, adapter);
          await _openSettingsSheet(tester, adapter);
          await tester.tap(find.byKey(const Key('theme-swatch-sepia')));
          await tester.pumpAndSettle();
          final int applied = adapter.appliedSettings.length;

          tester.platformDispatcher.platformBrightnessTestValue =
              Brightness.dark;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          await tester.pumpAndSettle();

          expect(adapter.appliedSettings.length, applied);
          expect(adapter.appliedSettings.last.theme, ReaderThemeKind.sepia);

          await _unmount(tester);
        });
      });

      testWidgets("a later app brightness change keeps a user's font size", (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = _settingsAdapter();
        await _open(tester, adapter);
        await _openSettingsSheet(tester, adapter);
        await tester.tap(find.byTooltip('Larger text'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Larger text'));
        await tester.pumpAndSettle();
        expect(adapter.appliedSettings.last.fontSize, 22);

        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await tester.pumpAndSettle();

        expect(adapter.appliedSettings.last.theme, ReaderThemeKind.dark);
        expect(adapter.appliedSettings.last.fontSize, 22);
        expect(adapter.appliedSettings.last.themeFollowsApp, isTrue);

        await _unmount(tester);
      });

      testWidgets('the first default is 18 times the system text scale, '
          'rounded to a step', (WidgetTester tester) async {
        final FakeReaderAdapter adapter = _settingsAdapter();
        await _open(tester, adapter, textScaler: const TextScaler.linear(1.5));

        expect(adapter.appliedSettings.first.fontSize, 28);

        await _unmount(tester);
      });

      group('persistence', () {
        testWidgets('nothing is saved until the user changes something, and '
            'the default follows the text scale at each open', (
          WidgetTester tester,
        ) async {
          final AppPrefs prefs = await AppPrefs.load();
          final FakeReaderAdapter first = _settingsAdapter();
          await _open(
            tester,
            first,
            prefs: prefs,
            textScaler: const TextScaler.linear(1.5),
          );
          expect(prefs.readerSettings, isNull);
          await _unmount(tester);

          final FakeReaderAdapter second = _settingsAdapter();
          await _open(tester, second, prefs: prefs);

          expect(second.appliedSettings.first.fontSize, 18);

          await _unmount(tester);
        });

        testWidgets('R3: a change from the sheet is saved, and a new scaffold '
            'over the same prefs starts from it', (WidgetTester tester) async {
          final AppPrefs prefs = await AppPrefs.load();
          final FakeReaderAdapter first = _settingsAdapter();
          await _open(tester, first, prefs: prefs);
          await _openSettingsSheet(tester, first);

          await tester.tap(find.byTooltip('Larger text'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Wide'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('theme-swatch-sepia')));
          await tester.pumpAndSettle();

          final ReadingSettings expected = first.appliedSettings.last;
          expect(expected.fontSize, 20);
          expect(expected.margin, 32);
          expect(expected.theme, ReaderThemeKind.sepia);
          expect(prefs.readerSettings, expected.toJson());
          expect(
            ReadingSettings.fromJson(
              prefs.readerSettings,
              brightness: Brightness.light,
            ),
            expected,
          );
          await _unmount(tester);

          // A fresh load of the store, as at the next app start.
          final AppPrefs reloaded = await AppPrefs.load();
          final FakeReaderAdapter second = _settingsAdapter();
          await _open(
            tester,
            second,
            prefs: reloaded,
            textScaler: const TextScaler.linear(1.5),
          );

          expect(second.appliedSettings.first, expected);
          expect(
            tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
            const ReaderPalettes().sepia.page,
          );

          await _unmount(tester);
        });

        testWidgets('a saved theme that follows the app still follows it', (
          WidgetTester tester,
        ) async {
          final AppPrefs prefs = await AppPrefs.load();
          final FakeReaderAdapter first = _settingsAdapter();
          await _open(tester, first, prefs: prefs);
          await _openSettingsSheet(tester, first);
          await tester.tap(find.byTooltip('Larger text'));
          await tester.pumpAndSettle();
          expect(prefs.readerSettings!['theme'], isNull);
          await _unmount(tester);

          tester.platformDispatcher.platformBrightnessTestValue =
              Brightness.dark;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final FakeReaderAdapter second = _settingsAdapter();
          await _open(tester, second, prefs: prefs);

          expect(second.appliedSettings.first.theme, ReaderThemeKind.dark);
          expect(second.appliedSettings.first.fontSize, 20);

          await _unmount(tester);
        });

        testWidgets('with no prefs and no env nothing is saved, and the sheet '
            'still works', (WidgetTester tester) async {
          final FakeReaderAdapter adapter = _settingsAdapter();
          await _open(tester, adapter);
          await _openSettingsSheet(tester, adapter);

          await tester.tap(find.byTooltip('Larger text'));
          await tester.pumpAndSettle();

          expect(adapter.appliedSettings.last.fontSize, 20);
          expect(tester.takeException(), isNull);

          await _unmount(tester);
        });
      });
    });

    group('insets', () {
      testWidgets('AC1: the renderer is padded by the cutout, and a larger '
          'viewPadding or a chrome toggle leaves it alone', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        final List<DisplayFeature> features = <DisplayFeature>[
          _cutout(const Rect.fromLTRB(180, 0, 220, 30)),
        ];
        await _open(
          tester,
          adapter,
          viewPadding: const EdgeInsets.only(top: 24),
          features: features,
        );
        expect(_rendererPadding(tester), const EdgeInsets.only(top: 30));
        final Size rendererSize = tester.getSize(find.byKey(_renderer));

        // The system bars hide or show, so the live padding changes.
        await tester.pumpWidget(
          _app(
            _reader(adapter),
            viewPadding: const EdgeInsets.fromLTRB(10, 120, 10, 90),
            features: features,
          ),
        );
        expect(_rendererPadding(tester), const EdgeInsets.only(top: 30));
        expect(tester.getSize(find.byKey(_renderer)), rendererSize);

        // The chrome toggles.
        await _tapAndSettle(tester, adapter, 0.5);
        expect(_backTooltip, findsOneWidget);
        expect(_rendererPadding(tester), const EdgeInsets.only(top: 30));
        expect(tester.getSize(find.byKey(_renderer)), rendererSize);

        await _unmount(tester);
      });

      testWidgets('AC1: with no cutout the renderer has no padding', (
        WidgetTester tester,
      ) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(
          tester,
          adapter,
          viewPadding: const EdgeInsets.only(top: 40, bottom: 20),
        );

        expect(_rendererPadding(tester), EdgeInsets.zero);

        await _unmount(tester);
      });

      testWidgets('AC12: the bars sit inside the live viewPadding', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(
          tester,
          adapter,
          viewPadding: const EdgeInsets.fromLTRB(20, 40, 16, 30),
        );
        adapter.emitProgress(_at(1, total: 0.5));
        await tester.pump();
        await _tapAndSettle(tester, adapter, 0.5);

        final Rect back = tester.getRect(_backTooltip);
        // The icon button is centred in the toolbar, below the 40 px inset.
        expect(back.top, 40 + (kToolbarHeight - back.height) / 2);
        expect(back.left, greaterThanOrEqualTo(20));
        final Rect topBar = tester.getRect(
          find.byKey(const Key('reader-top-bar')),
        );
        expect(topBar.top, 0);
        expect(topBar.height, 40 + kToolbarHeight);

        final Rect bottomBar = tester.getRect(
          find.byKey(const Key('reader-bottom-bar')),
        );
        expect(bottomBar.bottom, 800);
        final Rect label = tester.getRect(find.text('50%'));
        expect(label.bottom, lessThanOrEqualTo(800 - 30));
        expect(
          tester.getRect(find.text('50%')).right,
          lessThanOrEqualTo(400 - 16),
        );

        // A live change moves the bars.
        await tester.pumpWidget(
          _app(
            _reader(adapter),
            viewPadding: const EdgeInsets.fromLTRB(20, 60, 16, 30),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byKey(const Key('reader-top-bar'))).height,
          60 + kToolbarHeight,
        );

        await _unmount(tester);
      });
    });

    group('system UI', () {
      testWidgets('is immersive on open, edge to edge while the chrome shows '
          'and on dispose', (WidgetTester tester) async {
        final List<String> modes = <String>[];
        _recordSystemUi(tester, modes);
        final String immersive = SystemUiMode.immersiveSticky.toString();
        final String edge = SystemUiMode.edgeToEdge.toString();
        final FakeReaderAdapter adapter = FakeReaderAdapter();

        await _open(tester, adapter);
        expect(modes, <String>[immersive]);

        await _tapAndSettle(tester, adapter, 0.5);
        expect(modes, <String>[immersive, edge]);

        await _tapAndSettle(tester, adapter, 0.5);
        expect(modes, <String>[immersive, edge, immersive]);

        await tester.pumpWidget(const SizedBox.shrink());
        expect(modes, <String>[immersive, edge, immersive, edge]);
      });

      testWidgets('a page turn by tap returns to immersive', (
        WidgetTester tester,
      ) async {
        final List<String> modes = <String>[];
        _recordSystemUi(tester, modes);
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);
        await _tapAndSettle(tester, adapter, 0.5);

        await _tapAndSettle(tester, adapter, 0.9);

        expect(modes.last, SystemUiMode.immersiveSticky.toString());

        await _unmount(tester);
      });
    });

    group('load error', () {
      testWidgets('shows the error view, and removes only after the dialog '
          'confirms', (WidgetTester tester) async {
        int removes = 0;
        final List<String> modes = <String>[];
        _recordSystemUi(tester, modes);
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter, onRemove: () async => removes++);
        expect(find.byType(ErrorView), findsNothing);

        adapter.emitLoadError('boom');
        await tester.pumpAndSettle();
        // A later error changes nothing.
        adapter.emitLoadError('again');
        await tester.pumpAndSettle();

        expect(find.byType(ErrorView), findsOneWidget);
        expect(find.text("This book couldn't be opened."), findsOneWidget);
        expect(find.text(_title), findsOneWidget);
        expect(find.byKey(_renderer), findsNothing);
        expect(modes.last, SystemUiMode.edgeToEdge.toString());

        await tester.tap(find.text('Remove from library'));
        await tester.pumpAndSettle();
        expect(removes, 0);
        await tester.tap(find.widgetWithText(TextButton, 'Remove'));
        await tester.pumpAndSettle();

        expect(removes, 1);

        await _unmount(tester);
      });

      testWidgets('Back on the error view pops the route', (
        WidgetTester tester,
      ) async {
        final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await tester.pumpWidget(
          _app(const Text('library'), navigatorKey: navigator),
        );
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (BuildContext context) => _reader(adapter),
          ),
        );
        await tester.pump();
        adapter.emitLoadError();
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilledButton, 'Back'));
        await tester.pumpAndSettle();

        expect(find.text('library'), findsOneWidget);
        expect(find.byType(ErrorView), findsNothing);
      });
    });

    group('slots', () {
      testWidgets('a given slot is built in the top bar, with the progress', (
        WidgetTester tester,
      ) async {
        ReaderProgress? seen;
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(
          tester,
          adapter,
          contentsSlot: (BuildContext c, ReaderAdapter a, ReaderProgress? p) {
            seen = p;
            expect(a, same(adapter));
            return const Text('contents-slot');
          },
          bookmarkSlot: (BuildContext c, ReaderAdapter a, ReaderProgress? p) {
            return const Text('bookmark-slot');
          },
        );
        expect(find.text('contents-slot'), findsNothing);
        adapter.emitProgress(_at(1, chapter: 'One'));
        await tester.pump();

        await _tapAndSettle(tester, adapter, 0.5);

        expect(
          find.descendant(
            of: find.byKey(const Key('reader-top-bar')),
            matching: find.text('contents-slot'),
          ),
          findsOneWidget,
        );
        expect(find.text('bookmark-slot'), findsOneWidget);
        expect(seen?.chapterTitle, 'One');

        await _unmount(tester);
      });

      testWidgets('with no slots nothing is built, and there is no overflow '
          'menu without extra actions', (WidgetTester tester) async {
        final FakeReaderAdapter adapter = FakeReaderAdapter();
        await _open(tester, adapter);

        await _tapAndSettle(tester, adapter, 0.5);

        expect(find.text('contents-slot'), findsNothing);
        expect(find.byType(PopupMenuButton<ReaderAction>), findsNothing);
        expect(_backTooltip, findsOneWidget);

        await _unmount(tester);
      });

      testWidgets('extra actions show in the overflow menu and run', (
        WidgetTester tester,
      ) async {
        int picked = 0;
        final FakeReaderAdapter adapter = FakeReaderAdapter(
          extraActions: <ReaderAction>[
            ReaderAction(label: 'Zoom', onSelected: () => picked++),
          ],
        );
        await _open(tester, adapter);
        await _tapAndSettle(tester, adapter, 0.5);

        await tester.tap(find.byType(PopupMenuButton<ReaderAction>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Zoom'));
        await tester.pumpAndSettle();

        expect(picked, 1);

        await _unmount(tester);
      });
    });
  });
}
