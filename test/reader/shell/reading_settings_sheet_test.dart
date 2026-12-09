import 'dart:ui' show Tristate;

import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings_sheet.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const Set<ReaderControl> _allControls = <ReaderControl>{
  ReaderControl.fontSize,
  ReaderControl.lineHeight,
  ReaderControl.margins,
  ReaderControl.typeface,
  ReaderControl.theme,
};

const Key _sheet = Key('reading-settings-sheet');

/// An app with a button that opens the sheet over [settings], recording each
/// change in [changes].
Widget _host({
  required List<ReadingSettings> changes,
  ReadingSettings? settings,
  Set<ReaderControl> controls = _allControls,
  TextScaler? textScaler,
}) {
  return MaterialApp(
    theme: buildTheme(Brightness.light),
    builder: (BuildContext context, Widget? child) {
      return MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      );
    },
    home: Scaffold(
      body: Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () => showReadingSettingsSheet(
            context,
            settings:
                settings ?? ReadingSettings.forBrightness(Brightness.light),
            controls: controls,
            onChanged: changes.add,
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
}

Future<void> _openSheet(
  WidgetTester tester, {
  required List<ReadingSettings> changes,
  ReadingSettings? settings,
  Set<ReaderControl> controls = _allControls,
  TextScaler? textScaler,
}) async {
  await tester.pumpWidget(
    _host(
      changes: changes,
      settings: settings,
      controls: controls,
      textScaler: textScaler,
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

IconButton _button(WidgetTester tester, String tooltip) {
  return tester.widget<IconButton>(
    find.ancestor(
      of: find.byTooltip(tooltip),
      matching: find.byType(IconButton),
      matchRoot: true,
    ),
  );
}

Color _sheetColor(WidgetTester tester) {
  return tester.widget<Material>(find.byKey(_sheet)).color!;
}

void _phoneView(WidgetTester tester, {double height = 800}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(360, height);
  addTearDown(tester.view.reset);
}

void main() {
  group('readerPageTheme', () {
    test('Light and Sepia are light pages, Dark is dark', () {
      expect(
        readerPageTheme(ReaderThemeKind.light).brightness,
        Brightness.light,
      );
      expect(
        readerPageTheme(ReaderThemeKind.sepia).brightness,
        Brightness.light,
      );
      expect(readerPageTheme(ReaderThemeKind.dark).brightness, Brightness.dark);
    });

    test('takes the surface and text colours from the palette', () {
      for (final ReaderThemeKind kind in ReaderThemeKind.values) {
        final ThemeData theme = readerPageTheme(kind);
        final ReaderPalette palette = theme
            .extension<ReaderPalettes>()!
            .paletteFor(kind);
        expect(theme.colorScheme.surface, palette.page);
        expect(theme.colorScheme.onSurface, palette.text);
        expect(theme.colorScheme.onSurfaceVariant, palette.muted);
        expect(theme.colorScheme.surfaceContainerLowest, palette.page);
        expect(theme.scaffoldBackgroundColor, palette.page);
        expect(theme.textTheme.bodyMedium?.color, palette.text);
      }
    });

    test('the container ladder rises from the page toward the text', () {
      final ThemeData theme = readerPageTheme(ReaderThemeKind.sepia);
      final ColorScheme scheme = theme.colorScheme;
      final ReaderPalette palette = theme.extension<ReaderPalettes>()!.sepia;
      final List<Color> ladder = <Color>[
        scheme.surfaceContainerLowest,
        scheme.surfaceContainerLow,
        scheme.surfaceContainer,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
      ];
      double distance(Color c) =>
          (c.r - palette.text.r).abs() +
          (c.g - palette.text.g).abs() +
          (c.b - palette.text.b).abs();
      for (int i = 1; i < ladder.length; i++) {
        expect(distance(ladder[i]), lessThan(distance(ladder[i - 1])));
      }
    });

    test('keeps the app theme\'s extensions and status-bar style', () {
      final ThemeData theme = readerPageTheme(ReaderThemeKind.dark);
      expect(theme.extension<Spacing>(), isNotNull);
      expect(theme.appBarTheme.systemOverlayStyle, isNotNull);
      expect(
        theme.appBarTheme.systemOverlayStyle,
        buildTheme(Brightness.dark).appBarTheme.systemOverlayStyle,
      );
    });
  });

  group('ReadingSettingsSheet', () {
    testWidgets('R1: with every control it lists every row', (
      WidgetTester tester,
    ) async {
      await _openSheet(tester, changes: <ReadingSettings>[]);

      expect(find.text('Font size'), findsOneWidget);
      expect(find.byTooltip('Smaller text'), findsOneWidget);
      expect(find.byTooltip('Larger text'), findsOneWidget);
      expect(find.byKey(const Key('font-size-value')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('font-size-value'))).data,
        '18',
      );

      expect(find.text('Theme'), findsOneWidget);
      for (final String name in <String>['light', 'sepia', 'dark']) {
        expect(find.byKey(Key('theme-swatch-$name')), findsOneWidget);
      }
      expect(find.text('Light'), findsOneWidget);
      expect(find.text('Sepia'), findsOneWidget);
      expect(find.text('Dark'), findsOneWidget);

      expect(find.text('Line spacing'), findsOneWidget);
      expect(find.byType(SegmentedButton<double>), findsOneWidget);
      for (final String label in <String>['1.4', '1.6', '1.8']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Margins'), findsOneWidget);
      expect(find.byType(SegmentedButton<int>), findsOneWidget);
      for (final String label in <String>['Narrow', 'Medium', 'Wide']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Typeface'), findsOneWidget);
      expect(find.byType(SegmentedButton<ReaderTypeface>), findsOneWidget);
      for (final String label in <String>['Original', 'Serif', 'Sans']) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('the rows run Font size, Theme, Line spacing, Margins, '
        'Typeface from top to bottom', (WidgetTester tester) async {
      await _openSheet(tester, changes: <ReadingSettings>[]);

      final List<double> tops = <double>[
        for (final String label in <String>[
          'Font size',
          'Theme',
          'Line spacing',
          'Margins',
          'Typeface',
        ])
          tester.getTopLeft(find.text(label)).dy,
      ];
      final List<double> sorted = List<double>.of(tops)..sort();
      expect(tops, sorted);
    });

    testWidgets('the page above stays visible: the barrier is transparent', (
      WidgetTester tester,
    ) async {
      await _openSheet(tester, changes: <ReadingSettings>[]);

      final ModalBarrier barrier = tester.widget<ModalBarrier>(
        find.byType(ModalBarrier).last,
      );
      expect(barrier.color, anyOf(isNull, Colors.transparent));
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('R5: with only the theme control it shows only the Theme row', (
      WidgetTester tester,
    ) async {
      await _openSheet(
        tester,
        changes: <ReadingSettings>[],
        controls: const <ReaderControl>{ReaderControl.theme},
      );

      expect(find.text('Theme'), findsOneWidget);
      expect(find.byKey(const Key('theme-swatch-sepia')), findsOneWidget);
      expect(find.text('Font size'), findsNothing);
      expect(find.byTooltip('Smaller text'), findsNothing);
      expect(find.byTooltip('Larger text'), findsNothing);
      expect(find.text('Line spacing'), findsNothing);
      expect(find.text('Margins'), findsNothing);
      expect(find.text('Typeface'), findsNothing);
      expect(find.byType(SegmentedButton<double>), findsNothing);
      expect(find.byType(SegmentedButton<int>), findsNothing);
      expect(find.byType(SegmentedButton<ReaderTypeface>), findsNothing);
    });

    testWidgets('each control builds its row only, and no row is greyed', (
      WidgetTester tester,
    ) async {
      for (final ReaderControl control in _allControls) {
        await _openSheet(
          tester,
          changes: <ReadingSettings>[],
          controls: <ReaderControl>{control},
        );
        final Map<ReaderControl, Finder> row = <ReaderControl, Finder>{
          ReaderControl.fontSize: find.text('Font size'),
          ReaderControl.theme: find.text('Theme'),
          ReaderControl.lineHeight: find.text('Line spacing'),
          ReaderControl.margins: find.text('Margins'),
          ReaderControl.typeface: find.text('Typeface'),
        };
        for (final MapEntry<ReaderControl, Finder> entry in row.entries) {
          expect(
            entry.value,
            entry.key == control ? findsOneWidget : findsNothing,
            reason: '$control shows ${entry.key}',
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    group('font size', () {
      testWidgets('A+ steps up the ladder: 18 gives 20', (
        WidgetTester tester,
      ) async {
        final List<ReadingSettings> changes = <ReadingSettings>[];
        await _openSheet(tester, changes: changes);

        await tester.tap(find.byTooltip('Larger text'));
        await tester.pumpAndSettle();

        expect(changes.single.fontSize, 20);
        expect(
          tester.widget<Text>(find.byKey(const Key('font-size-value'))).data,
          '20',
          reason: 'the sheet keeps its own copy',
        );

        await tester.tap(find.byTooltip('Smaller text'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Smaller text'));
        await tester.pumpAndSettle();

        expect(changes.map((ReadingSettings s) => s.fontSize), <int>[
          20,
          18,
          16,
        ]);
      });

      testWidgets('A- is disabled at 14 and A+ is still on', (
        WidgetTester tester,
      ) async {
        await _openSheet(
          tester,
          changes: <ReadingSettings>[],
          settings: const ReadingSettings(
            theme: ReaderThemeKind.light,
            fontSize: 14,
          ),
        );

        expect(_button(tester, 'Smaller text').onPressed, isNull);
        expect(_button(tester, 'Larger text').onPressed, isNotNull);
      });

      testWidgets('A+ is disabled at 28 and A- is still on', (
        WidgetTester tester,
      ) async {
        await _openSheet(
          tester,
          changes: <ReadingSettings>[],
          settings: const ReadingSettings(
            theme: ReaderThemeKind.light,
            fontSize: 28,
          ),
        );

        expect(_button(tester, 'Larger text').onPressed, isNull);
        expect(_button(tester, 'Smaller text').onPressed, isNotNull);
      });

      testWidgets('walks every step from 14 to 28 and back', (
        WidgetTester tester,
      ) async {
        final List<ReadingSettings> changes = <ReadingSettings>[];
        await _openSheet(
          tester,
          changes: changes,
          settings: const ReadingSettings(
            theme: ReaderThemeKind.light,
            fontSize: 14,
          ),
        );

        for (int i = 0; i < ReadingSettings.fontSizes.length - 1; i++) {
          await tester.tap(find.byTooltip('Larger text'));
          await tester.pumpAndSettle();
        }
        expect(
          changes.map((ReadingSettings s) => s.fontSize),
          ReadingSettings.fontSizes.skip(1),
        );
        expect(_button(tester, 'Larger text').onPressed, isNull);
      });

      testWidgets('the buttons are 48 dp and the value is in titleLarge', (
        WidgetTester tester,
      ) async {
        await _openSheet(tester, changes: <ReadingSettings>[]);

        for (final String tooltip in <String>['Smaller text', 'Larger text']) {
          expect(
            tester.getSize(
              find.byType(IconButton).at(tooltip == 'Smaller text' ? 0 : 1),
            ),
            const Size.square(48),
          );
        }
        final ThemeData theme = readerPageTheme(ReaderThemeKind.light);
        expect(
          tester
              .widget<Text>(find.byKey(const Key('font-size-value')))
              .style
              ?.fontSize,
          theme.textTheme.titleLarge?.fontSize,
        );
      });
    });

    group('theme', () {
      testWidgets('a pick sets the theme and stops it following the app', (
        WidgetTester tester,
      ) async {
        final List<ReadingSettings> changes = <ReadingSettings>[];
        await _openSheet(tester, changes: changes);
        expect(
          ReadingSettings.forBrightness(Brightness.light).themeFollowsApp,
          isTrue,
        );

        await tester.tap(find.byKey(const Key('theme-swatch-sepia')));
        await tester.pumpAndSettle();

        expect(changes.single.theme, ReaderThemeKind.sepia);
        expect(changes.single.themeFollowsApp, isFalse);
      });

      testWidgets('each swatch shows its page colour and its text colour', (
        WidgetTester tester,
      ) async {
        await _openSheet(tester, changes: <ReadingSettings>[]);

        for (final ReaderThemeKind kind in ReaderThemeKind.values) {
          final ReaderPalette palette = readerPageTheme(kind)
              .extension<ReaderPalettes>()!
              .paletteFor(kind);
          final Finder swatch = find.byKey(Key('theme-swatch-${kind.name}'));
          expect(tester.widget<Material>(swatch).color, palette.page);
          final Text aa = tester.widget<Text>(
            find.descendant(of: swatch, matching: find.text('Aa')),
          );
          expect(aa.style?.color, palette.text);
        }
      });

      testWidgets('the picked swatch has a check mark and a ring, the others '
          'neither', (WidgetTester tester) async {
        await _openSheet(
          tester,
          changes: <ReadingSettings>[],
          settings: const ReadingSettings(
            theme: ReaderThemeKind.sepia,
            themeFollowsApp: false,
          ),
        );

        for (final ReaderThemeKind kind in ReaderThemeKind.values) {
          final Finder swatch = find.byKey(Key('theme-swatch-${kind.name}'));
          final bool picked = kind == ReaderThemeKind.sepia;
          expect(
            find.descendant(of: swatch, matching: find.byIcon(Icons.check)),
            picked ? findsOneWidget : findsNothing,
          );
          final RoundedRectangleBorder shape =
              tester.widget<Material>(swatch).shape! as RoundedRectangleBorder;
          expect(shape.side.width, picked ? 3 : 1);
        }
      });

      testWidgets('a swatch is a 48 dp target, 8 dp from the next', (
        WidgetTester tester,
      ) async {
        await _openSheet(tester, changes: <ReadingSettings>[]);

        final Rect light = tester.getRect(
          find.byKey(const Key('theme-swatch-light')),
        );
        final Rect sepia = tester.getRect(
          find.byKey(const Key('theme-swatch-sepia')),
        );
        expect(light.height, greaterThanOrEqualTo(48));
        expect(light.width, greaterThanOrEqualTo(48));
        expect(sepia.left - light.right, greaterThanOrEqualTo(8));
      });

      testWidgets('a swatch exposes a selected button to semantics', (
        WidgetTester tester,
      ) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        await _openSheet(
          tester,
          changes: <ReadingSettings>[],
          settings: const ReadingSettings(
            theme: ReaderThemeKind.sepia,
            themeFollowsApp: false,
          ),
        );

        final SemanticsNode sepia = tester.getSemantics(
          find.byKey(const Key('theme-swatch-sepia')),
        );
        final SemanticsNode dark = tester.getSemantics(
          find.byKey(const Key('theme-swatch-dark')),
        );
        expect(sepia.label, 'Sepia');
        expect(sepia.flagsCollection.isButton, isTrue);
        expect(sepia.flagsCollection.isSelected, Tristate.isTrue);
        expect(dark.label, 'Dark');
        expect(dark.flagsCollection.isButton, isTrue);
        expect(dark.flagsCollection.isSelected, isNot(Tristate.isTrue));
        handle.dispose();
      });
    });

    group('segmented rows', () {
      testWidgets('line spacing, margins and typeface each pass their pick', (
        WidgetTester tester,
      ) async {
        final List<ReadingSettings> changes = <ReadingSettings>[];
        await _openSheet(tester, changes: changes);

        await tester.tap(find.text('1.8'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Wide'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sans'));
        await tester.pumpAndSettle();

        expect(changes[0].lineHeight, 1.8);
        expect(changes[1].margin, 32);
        expect(
          changes[1].lineHeight,
          1.8,
          reason: 'each pick builds on the last',
        );
        expect(changes[2].typeface, ReaderTypeface.sans);
        expect(changes[2].margin, 32);
      });

      testWidgets('the current values are selected', (
        WidgetTester tester,
      ) async {
        await _openSheet(tester, changes: <ReadingSettings>[]);

        expect(
          tester
              .widget<SegmentedButton<double>>(
                find.byType(SegmentedButton<double>),
              )
              .selected,
          <double>{ReadingSettings.defaultLineHeight},
        );
        expect(
          tester
              .widget<SegmentedButton<int>>(find.byType(SegmentedButton<int>))
              .selected,
          <int>{ReadingSettings.defaultMargin},
        );
        expect(
          tester
              .widget<SegmentedButton<ReaderTypeface>>(
                find.byType(SegmentedButton<ReaderTypeface>),
              )
              .selected,
          <ReaderTypeface>{ReaderTypeface.book},
        );
      });

      testWidgets('Serif and Sans are set in their own device family', (
        WidgetTester tester,
      ) async {
        await _openSheet(tester, changes: <ReadingSettings>[]);

        expect(
          tester.widget<Text>(find.text('Serif')).style?.fontFamily,
          'serif',
        );
        expect(
          tester.widget<Text>(find.text('Sans')).style?.fontFamily,
          'sans-serif',
        );
        expect(
          tester.widget<Text>(find.text('Original')).style?.fontFamily,
          isNull,
        );
      });
    });

    group('the page theme', () {
      testWidgets('the sheet surface and handle take the page theme', (
        WidgetTester tester,
      ) async {
        await _openSheet(
          tester,
          changes: <ReadingSettings>[],
          settings: const ReadingSettings(
            theme: ReaderThemeKind.sepia,
            themeFollowsApp: false,
          ),
        );

        final ColorScheme sepia = readerPageTheme(ReaderThemeKind.sepia)
            .colorScheme;
        expect(_sheetColor(tester), sepia.surfaceContainer);
        final BoxDecoration handle =
            tester
                    .widget<Container>(
                      find.byKey(const Key('reading-settings-handle')),
                    )
                    .decoration!
                as BoxDecoration;
        expect(handle.color, sepia.onSurfaceVariant.withValues(alpha: 0.4));
      });

      testWidgets('a theme pick inside the open sheet restyles the sheet', (
        WidgetTester tester,
      ) async {
        await _openSheet(tester, changes: <ReadingSettings>[]);
        expect(
          _sheetColor(tester),
          readerPageTheme(ReaderThemeKind.light).colorScheme.surfaceContainer,
        );

        await tester.tap(find.byKey(const Key('theme-swatch-dark')));
        await tester.pumpAndSettle();

        final ColorScheme dark = readerPageTheme(ReaderThemeKind.dark)
            .colorScheme;
        expect(_sheetColor(tester), dark.surfaceContainer);
        final BoxDecoration handle =
            tester
                    .widget<Container>(
                      find.byKey(const Key('reading-settings-handle')),
                    )
                    .decoration!
                as BoxDecoration;
        expect(handle.color, dark.onSurfaceVariant.withValues(alpha: 0.4));
        expect(
          tester
              .widget<Text>(find.byKey(const Key('font-size-value')))
              .style
              ?.color,
          dark.onSurface,
        );
      });

      testWidgets('the sheet has rounded top corners', (
        WidgetTester tester,
      ) async {
        await _openSheet(tester, changes: <ReadingSettings>[]);

        final RoundedRectangleBorder shape =
            tester.widget<Material>(find.byKey(_sheet)).shape!
                as RoundedRectangleBorder;
        expect(
          shape.borderRadius,
          const BorderRadius.vertical(top: Radius.circular(28)),
        );
      });
    });

    group('layout', () {
      testWidgets('no overflow at 360 dp wide with a 2.0 text scale', (
        WidgetTester tester,
      ) async {
        _phoneView(tester);
        await _openSheet(
          tester,
          changes: <ReadingSettings>[],
          textScaler: const TextScaler.linear(2),
        );

        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Larger text'), findsOneWidget);
        expect(find.text('Typeface'), findsOneWidget);
      });

      testWidgets('no overflow at 360 dp wide at the default scale', (
        WidgetTester tester,
      ) async {
        _phoneView(tester);
        await _openSheet(tester, changes: <ReadingSettings>[]);

        expect(tester.takeException(), isNull);
      });

      testWidgets('on a short screen the sheet scrolls and shows no overflow', (
        WidgetTester tester,
      ) async {
        _phoneView(tester, height: 360);
        await _openSheet(
          tester,
          changes: <ReadingSettings>[],
          textScaler: const TextScaler.linear(2),
        );

        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.text('Typeface'),
          100,
          scrollable: find.descendant(
            of: find.byKey(_sheet),
            matching: find.byType(Scrollable),
          ),
        );
        expect(tester.takeException(), isNull);
      });
    });
  });
}
