import 'dart:convert';

import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

ReadingSettings _roundTrip(ReadingSettings value, Brightness brightness) {
  final Object? decoded = jsonDecode(jsonEncode(value.toJson()));
  return ReadingSettings.fromJson(decoded, brightness: brightness);
}

void main() {
  group('ReadingSettings', () {
    test('forBrightness gives the dark reader theme for dark', () {
      expect(
        ReadingSettings.forBrightness(Brightness.dark).theme,
        ReaderThemeKind.dark,
      );
    });

    test('forBrightness gives the light reader theme for light', () {
      expect(
        ReadingSettings.forBrightness(Brightness.light).theme,
        ReaderThemeKind.light,
      );
    });

    test('is a value type', () {
      const ReadingSettings a = ReadingSettings(theme: ReaderThemeKind.sepia);
      const ReadingSettings b = ReadingSettings(theme: ReaderThemeKind.sepia);
      const ReadingSettings c = ReadingSettings(theme: ReaderThemeKind.dark);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == c, isFalse);
    });

    test('forBrightness has the defaults and follows the app', () {
      final ReadingSettings settings = ReadingSettings.forBrightness(
        Brightness.dark,
      );

      expect(settings.fontSize, 18);
      expect(settings.lineHeight, 1.6);
      expect(settings.margin, 24);
      expect(settings.typeface, ReaderTypeface.book);
      expect(settings.themeFollowsApp, isTrue);
    });

    test('the constructor defaults every field but the theme', () {
      const ReadingSettings settings = ReadingSettings(
        theme: ReaderThemeKind.sepia,
      );

      expect(settings.fontSize, ReadingSettings.defaultFontSize);
      expect(settings.lineHeight, 1.6);
      expect(settings.margin, 24);
      expect(settings.typeface, ReaderTypeface.book);
      expect(settings.themeFollowsApp, isTrue);
    });

    test('the steps are the agreed ladders', () {
      expect(ReadingSettings.fontSizes, <int>[14, 16, 18, 20, 22, 25, 28]);
      expect(ReadingSettings.lineHeights, <double>[1.4, 1.6, 1.8]);
      expect(ReadingSettings.margins, <int>[16, 24, 32]);
    });

    test('defaults scales the font size from the text scaler', () {
      int sizeFor(double scale) => ReadingSettings.defaults(
        brightness: Brightness.light,
        textScaler: TextScaler.linear(scale),
      ).fontSize;

      expect(sizeFor(1.0), 18);
      expect(sizeFor(1.3), 22);
      expect(sizeFor(2.0), 28);
    });

    test('defaults keeps the other defaults and the brightness theme', () {
      final ReadingSettings settings = ReadingSettings.defaults(
        brightness: Brightness.dark,
        textScaler: TextScaler.noScaling,
      );

      expect(settings, ReadingSettings.forBrightness(Brightness.dark));
    });

    test('nearestFontSize picks the nearest step', () {
      expect(ReadingSettings.nearestFontSize(36), 28);
      expect(ReadingSettings.nearestFontSize(10), 14);
      expect(ReadingSettings.nearestFontSize(14), 14);
      expect(ReadingSettings.nearestFontSize(28), 28);
      expect(ReadingSettings.nearestFontSize(23.4), 22);
      expect(ReadingSettings.nearestFontSize(18), 18);
    });

    test('nearestFontSize sends a tie to the larger step', () {
      expect(ReadingSettings.nearestFontSize(23.5), 25);
      expect(ReadingSettings.nearestFontSize(17), 18);
    });

    test('withBrightness follows the app only while the theme follows it', () {
      final ReadingSettings following = ReadingSettings.forBrightness(
        Brightness.light,
      );
      final ReadingSettings picked = following.copyWith(
        theme: ReaderThemeKind.sepia,
        themeFollowsApp: false,
      );

      final ReadingSettings dark = following.withBrightness(Brightness.dark);
      expect(dark.theme, ReaderThemeKind.dark);
      expect(dark.themeFollowsApp, isTrue);
      expect(picked.withBrightness(Brightness.dark), same(picked));
    });

    test('copyWith changes only the fields given', () {
      final ReadingSettings base = ReadingSettings.forBrightness(
        Brightness.light,
      );
      final ReadingSettings changed = base.copyWith(
        theme: ReaderThemeKind.sepia,
        fontSize: 25,
        lineHeight: 1.8,
        margin: 32,
        typeface: ReaderTypeface.sans,
        themeFollowsApp: false,
      );

      expect(changed.theme, ReaderThemeKind.sepia);
      expect(changed.fontSize, 25);
      expect(changed.lineHeight, 1.8);
      expect(changed.margin, 32);
      expect(changed.typeface, ReaderTypeface.sans);
      expect(changed.themeFollowsApp, isFalse);
      expect(base.copyWith(), base);
    });

    test('sameLayout ignores the theme fields only', () {
      final ReadingSettings base = ReadingSettings.forBrightness(
        Brightness.light,
      );

      expect(
        base.sameLayout(
          base.copyWith(theme: ReaderThemeKind.sepia, themeFollowsApp: false),
        ),
        isTrue,
      );
      expect(base.sameLayout(base.copyWith(fontSize: 20)), isFalse);
      expect(base.sameLayout(base.copyWith(lineHeight: 1.4)), isFalse);
      expect(base.sameLayout(base.copyWith(margin: 16)), isFalse);
      expect(
        base.sameLayout(base.copyWith(typeface: ReaderTypeface.serif)),
        isFalse,
      );
    });

    test('equality and hashCode cover every field', () {
      final ReadingSettings base = ReadingSettings.forBrightness(
        Brightness.light,
      );
      final List<ReadingSettings> others = <ReadingSettings>[
        base.copyWith(theme: ReaderThemeKind.dark),
        base.copyWith(fontSize: 20),
        base.copyWith(lineHeight: 1.8),
        base.copyWith(margin: 32),
        base.copyWith(typeface: ReaderTypeface.serif),
        base.copyWith(themeFollowsApp: false),
      ];

      expect(base.copyWith(), base);
      expect(base.copyWith().hashCode, base.hashCode);
      for (final ReadingSettings other in others) {
        expect(other == base, isFalse);
      }
    });

    group('JSON', () {
      const ReadingSettings picked = ReadingSettings(
        theme: ReaderThemeKind.sepia,
        fontSize: 25,
        lineHeight: 1.8,
        margin: 32,
        typeface: ReaderTypeface.serif,
        themeFollowsApp: false,
      );

      ReadingSettings read(Map<String, Object?> json) =>
          ReadingSettings.fromJson(json, brightness: Brightness.light);

      test('toJson writes every field, with a null theme while following', () {
        expect(picked.toJson(), <String, Object?>{
          'fontSize': 25,
          'lineHeight': 1.8,
          'margin': 32,
          'typeface': 'serif',
          'theme': 'sepia',
        });
        expect(
          ReadingSettings.forBrightness(Brightness.light).toJson()['theme'],
          isNull,
        );
      });

      test('a value with a picked theme survives encode and decode', () {
        expect(_roundTrip(picked, Brightness.light), picked);
        expect(_roundTrip(picked, Brightness.dark), picked);
      });

      test('a value that follows the app follows the given brightness', () {
        final ReadingSettings following = ReadingSettings.forBrightness(
          Brightness.light,
        ).copyWith(fontSize: 22, typeface: ReaderTypeface.sans);

        final ReadingSettings back = _roundTrip(following, Brightness.dark);

        expect(back.themeFollowsApp, isTrue);
        expect(back.theme, ReaderThemeKind.dark);
        expect(back.fontSize, 22);
        expect(back.typeface, ReaderTypeface.sans);
        expect(back.sameLayout(following), isTrue);
      });

      test('every theme, typeface and step survives a round trip', () {
        final ReadingSettings base = ReadingSettings.forBrightness(
          Brightness.light,
        );
        for (final ReaderThemeKind theme in ReaderThemeKind.values) {
          for (final ReaderTypeface typeface in ReaderTypeface.values) {
            final ReadingSettings value = ReadingSettings(
              theme: theme,
              typeface: typeface,
              themeFollowsApp: false,
            );
            expect(_roundTrip(value, Brightness.light), value);
          }
        }
        for (final int size in ReadingSettings.fontSizes) {
          final ReadingSettings value = base.copyWith(fontSize: size);
          expect(_roundTrip(value, Brightness.light), value);
        }
        for (final double height in ReadingSettings.lineHeights) {
          final ReadingSettings value = base.copyWith(lineHeight: height);
          expect(_roundTrip(value, Brightness.light), value);
        }
        for (final int margin in ReadingSettings.margins) {
          final ReadingSettings value = base.copyWith(margin: margin);
          expect(_roundTrip(value, Brightness.light), value);
        }
      });

      test('a value that is not a map gives the brightness defaults', () {
        final ReadingSettings expected = ReadingSettings.forBrightness(
          Brightness.dark,
        );

        for (final Object? json in <Object?>[
          null,
          <Object?>[1, 2],
          'x',
          3,
        ]) {
          expect(
            ReadingSettings.fromJson(json, brightness: Brightness.dark),
            expected,
          );
        }
      });

      test('a mistyped field gives that field its default', () {
        final ReadingSettings back = ReadingSettings.fromJson(<String, Object?>{
          'fontSize': '22',
          'lineHeight': true,
          'margin': <Object?>[],
          'typeface': 3,
          'theme': 7,
        }, brightness: Brightness.dark);

        expect(back, ReadingSettings.forBrightness(Brightness.dark));
      });

      test('one bad field leaves the others as saved', () {
        final ReadingSettings back = read(<String, Object?>{
          'fontSize': 'big',
          'lineHeight': 1.8,
          'margin': 16,
          'typeface': 'sans',
          'theme': 'dark',
        });

        expect(back.fontSize, 18);
        expect(back.lineHeight, 1.8);
        expect(back.margin, 16);
        expect(back.typeface, ReaderTypeface.sans);
        expect(back.theme, ReaderThemeKind.dark);
        expect(back.themeFollowsApp, isFalse);
      });

      test('an unknown theme or typeface name gives the default', () {
        final ReadingSettings back = ReadingSettings.fromJson(<String, Object?>{
          'typeface': 'comic',
          'theme': 'neon',
        }, brightness: Brightness.dark);

        expect(back.typeface, ReaderTypeface.book);
        expect(back.theme, ReaderThemeKind.dark);
        expect(back.themeFollowsApp, isTrue);
      });

      test('a missing field gives the default', () {
        expect(
          read(<String, Object?>{}),
          ReadingSettings.forBrightness(Brightness.light),
        );
      });

      test('a number off the ladder snaps to the nearest step', () {
        expect(read(<String, Object?>{'fontSize': 19}).fontSize, 20);
        expect(read(<String, Object?>{'fontSize': 17}).fontSize, 18);
        expect(read(<String, Object?>{'fontSize': 99}).fontSize, 28);
        expect(read(<String, Object?>{'fontSize': 1}).fontSize, 14);
        expect(read(<String, Object?>{'fontSize': 21.0}).fontSize, 22);
        expect(read(<String, Object?>{'lineHeight': 2.5}).lineHeight, 1.8);
        expect(read(<String, Object?>{'lineHeight': 1}).lineHeight, 1.4);
        expect(read(<String, Object?>{'lineHeight': 2}).lineHeight, 1.8);
        expect(read(<String, Object?>{'margin': 20}).margin, 24);
        expect(read(<String, Object?>{'margin': 28.0}).margin, 32);
        expect(read(<String, Object?>{'margin': 0}).margin, 16);
      });

      test('a non-finite number gives the default', () {
        final ReadingSettings back = read(<String, Object?>{
          'fontSize': double.nan,
          'lineHeight': double.infinity,
          'margin': double.negativeInfinity,
        });

        expect(back, ReadingSettings.forBrightness(Brightness.light));
      });
    });
  });
}
