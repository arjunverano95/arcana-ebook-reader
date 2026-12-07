import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'contrast.dart';

const double _textMin = 4.5;
const double _edgeMin = 3.0;

typedef _Role = Color Function(ColorScheme scheme);

class _Pair {
  const _Pair(this.name, this.foreground, this.background, this.minimum);

  final String name;
  final _Role foreground;
  final _Role background;
  final double minimum;
}

final Map<String, _Role> _surfaces = <String, _Role>{
  'surface': (ColorScheme s) => s.surface,
  'surfaceDim': (ColorScheme s) => s.surfaceDim,
  'surfaceBright': (ColorScheme s) => s.surfaceBright,
  'surfaceContainerLowest': (ColorScheme s) => s.surfaceContainerLowest,
  'surfaceContainerLow': (ColorScheme s) => s.surfaceContainerLow,
  'surfaceContainer': (ColorScheme s) => s.surfaceContainer,
  'surfaceContainerHigh': (ColorScheme s) => s.surfaceContainerHigh,
  'surfaceContainerHighest': (ColorScheme s) => s.surfaceContainerHighest,
};

const List<String> _outlineSurfaces = <String>[
  'surface',
  'surfaceContainerLow',
  'surfaceContainer',
  'surfaceContainerHigh',
  'surfaceContainerHighest',
];

final Map<String, _Role> _foregrounds = <String, _Role>{
  'onSurface': (ColorScheme s) => s.onSurface,
  'onSurfaceVariant': (ColorScheme s) => s.onSurfaceVariant,
  'outline': (ColorScheme s) => s.outline,
  'primary': (ColorScheme s) => s.primary,
  'error': (ColorScheme s) => s.error,
  'onPrimary': (ColorScheme s) => s.onPrimary,
  'onPrimaryContainer': (ColorScheme s) => s.onPrimaryContainer,
  'primaryContainer': (ColorScheme s) => s.primaryContainer,
  'onSecondary': (ColorScheme s) => s.onSecondary,
  'secondary': (ColorScheme s) => s.secondary,
  'onSecondaryContainer': (ColorScheme s) => s.onSecondaryContainer,
  'secondaryContainer': (ColorScheme s) => s.secondaryContainer,
  'onTertiary': (ColorScheme s) => s.onTertiary,
  'tertiary': (ColorScheme s) => s.tertiary,
  'onTertiaryContainer': (ColorScheme s) => s.onTertiaryContainer,
  'tertiaryContainer': (ColorScheme s) => s.tertiaryContainer,
  'onError': (ColorScheme s) => s.onError,
  'onErrorContainer': (ColorScheme s) => s.onErrorContainer,
  'errorContainer': (ColorScheme s) => s.errorContainer,
  'onInverseSurface': (ColorScheme s) => s.onInverseSurface,
  'inverseSurface': (ColorScheme s) => s.inverseSurface,
  'inversePrimary': (ColorScheme s) => s.inversePrimary,
  'onPrimaryFixed': (ColorScheme s) => s.onPrimaryFixed,
  'primaryFixed': (ColorScheme s) => s.primaryFixed,
  'onPrimaryFixedVariant': (ColorScheme s) => s.onPrimaryFixedVariant,
  'onSecondaryFixed': (ColorScheme s) => s.onSecondaryFixed,
  'secondaryFixed': (ColorScheme s) => s.secondaryFixed,
  'onSecondaryFixedVariant': (ColorScheme s) => s.onSecondaryFixedVariant,
  'onTertiaryFixed': (ColorScheme s) => s.onTertiaryFixed,
  'tertiaryFixed': (ColorScheme s) => s.tertiaryFixed,
  'onTertiaryFixedVariant': (ColorScheme s) => s.onTertiaryFixedVariant,
};

_Pair _pair(String foreground, String background, double minimum) {
  final _Role fg = _foregrounds[foreground]!;
  final _Role bg = _surfaces[background] ?? _foregrounds[background]!;
  return _Pair('$foreground on $background', fg, bg, minimum);
}

List<_Pair> _schemePairs() {
  final List<_Pair> pairs = <_Pair>[];
  for (final String surface in _surfaces.keys) {
    pairs.add(_pair('onSurface', surface, _textMin));
    pairs.add(_pair('onSurfaceVariant', surface, _textMin));
  }
  pairs.add(_pair('primary', 'surface', _textMin));
  pairs.add(_pair('primary', 'surfaceContainerLow', _textMin));
  pairs.add(_pair('error', 'surface', _textMin));
  const List<(String, String)> onPairs = <(String, String)>[
    ('onPrimary', 'primary'),
    ('onPrimaryContainer', 'primaryContainer'),
    ('onSecondary', 'secondary'),
    ('onSecondaryContainer', 'secondaryContainer'),
    ('onTertiary', 'tertiary'),
    ('onTertiaryContainer', 'tertiaryContainer'),
    ('onError', 'error'),
    ('onErrorContainer', 'errorContainer'),
    ('onInverseSurface', 'inverseSurface'),
    ('inversePrimary', 'inverseSurface'),
    ('onPrimaryFixed', 'primaryFixed'),
    ('onPrimaryFixedVariant', 'primaryFixed'),
    ('onSecondaryFixed', 'secondaryFixed'),
    ('onSecondaryFixedVariant', 'secondaryFixed'),
    ('onTertiaryFixed', 'tertiaryFixed'),
    ('onTertiaryFixedVariant', 'tertiaryFixed'),
  ];
  for (final (String fg, String bg) in onPairs) {
    pairs.add(_pair(fg, bg, _textMin));
  }
  for (final String surface in _outlineSurfaces) {
    pairs.add(_pair('outline', surface, _edgeMin));
  }
  return pairs;
}

String _label(Brightness brightness) {
  return brightness == Brightness.light ? 'light scheme' : 'dark scheme';
}

void main() {
  group('contrast instrument', () {
    test('white on black is 21.00', () {
      expect(contrastRatio(Colors.white, Colors.black), closeTo(21.0, 0.005));
    });

    test('#767676 on white is 4.54', () {
      expect(
        contrastRatio(const Color(0xFF767676), Colors.white),
        closeTo(4.54, 0.005),
      );
    });
  });

  for (final Brightness brightness in Brightness.values) {
    group('${_label(brightness)} contrast', () {
      final ColorScheme scheme = buildTheme(brightness).colorScheme;
      for (final _Pair pair in _schemePairs()) {
        test('${pair.name} is at least ${pair.minimum}:1', () {
          final double ratio = contrastRatio(
            pair.foreground(scheme),
            pair.background(scheme),
          );
          expect(
            ratio,
            greaterThanOrEqualTo(pair.minimum),
            reason: '${pair.name} measured ${ratio.toStringAsFixed(2)}:1',
          );
        });
      }
    });
  }

  for (final ReaderThemeKind kind in ReaderThemeKind.values) {
    group('${kind.name} reader palette contrast', () {
      final ReaderPalette palette = buildTheme(Brightness.light)
          .extension<ReaderPalettes>()!
          .paletteFor(kind);

      test('text on page is at least $_textMin:1', () {
        final double ratio = contrastRatio(palette.text, palette.page);
        expect(
          ratio,
          greaterThanOrEqualTo(_textMin),
          reason: 'text on page measured ${ratio.toStringAsFixed(2)}:1',
        );
      });

      test('muted on page is at least $_textMin:1', () {
        final double ratio = contrastRatio(palette.muted, palette.page);
        expect(
          ratio,
          greaterThanOrEqualTo(_textMin),
          reason: 'muted on page measured ${ratio.toStringAsFixed(2)}:1',
        );
      });
    });
  }

  group('extension registration', () {
    for (final Brightness brightness in Brightness.values) {
      test('${_label(brightness)} registers Spacing and ReaderPalettes', () {
        final ThemeData theme = buildTheme(brightness);
        expect(theme.extension<Spacing>(), isNotNull);
        expect(theme.extension<ReaderPalettes>(), isNotNull);
      });
    }

    test('both themes share one ReaderPalettes instance', () {
      expect(
        identical(
          buildTheme(Brightness.light).extension<ReaderPalettes>(),
          buildTheme(Brightness.dark).extension<ReaderPalettes>(),
        ),
        isTrue,
      );
    });

    test('paletteFor returns the palette of each kind', () {
      const ReaderPalettes palettes = ReaderPalettes();
      expect(palettes.paletteFor(ReaderThemeKind.light), same(palettes.light));
      expect(palettes.paletteFor(ReaderThemeKind.sepia), same(palettes.sepia));
      expect(palettes.paletteFor(ReaderThemeKind.dark), same(palettes.dark));
    });
  });

  for (final Brightness brightness in Brightness.values) {
    group('${_label(brightness)} type scale', () {
      final TextTheme textTheme = buildTheme(brightness).textTheme;
      final Map<String, TextStyle?> roles = <String, TextStyle?>{
        'displayLarge': textTheme.displayLarge,
        'displayMedium': textTheme.displayMedium,
        'displaySmall': textTheme.displaySmall,
        'headlineLarge': textTheme.headlineLarge,
        'headlineMedium': textTheme.headlineMedium,
        'headlineSmall': textTheme.headlineSmall,
        'titleLarge': textTheme.titleLarge,
        'titleMedium': textTheme.titleMedium,
        'titleSmall': textTheme.titleSmall,
        'bodyLarge': textTheme.bodyLarge,
        'bodyMedium': textTheme.bodyMedium,
        'bodySmall': textTheme.bodySmall,
        'labelLarge': textTheme.labelLarge,
        'labelMedium': textTheme.labelMedium,
        'labelSmall': textTheme.labelSmall,
      };

      test('covers all 15 roles', () {
        expect(roles.length, 15);
      });

      for (final MapEntry<String, TextStyle?> role in roles.entries) {
        test('${role.key} is at least 12', () {
          expect(role.value?.fontSize, isNotNull);
          expect(role.value!.fontSize!, greaterThanOrEqualTo(12));
        });
      }

      test('bodyLarge is at least 16', () {
        expect(textTheme.bodyLarge!.fontSize!, greaterThanOrEqualTo(16));
      });

      test('titleMedium is at least 16', () {
        expect(textTheme.titleMedium!.fontSize!, greaterThanOrEqualTo(16));
      });

      test('bodyMedium is at least 14', () {
        expect(textTheme.bodyMedium!.fontSize!, greaterThanOrEqualTo(14));
      });
    });
  }

  group('spacing ladder', () {
    test('values are 4, 8, 12, 16, 24, 32 and 48', () {
      const Spacing space = Spacing();
      expect(
        <double>[
          space.xxs,
          space.xs,
          space.sm,
          space.md,
          space.lg,
          space.xl,
          space.xxl,
        ],
        <double>[4, 8, 12, 16, 24, 32, 48],
      );
    });

    testWidgets('context.space reads the ladder from the theme', (
      WidgetTester tester,
    ) async {
      late Spacing read;
      await tester.pumpWidget(
        Theme(
          data: buildTheme(Brightness.light),
          child: Builder(
            builder: (BuildContext context) {
              read = context.space;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(read.md, 16);
      expect(read.xxl, 48);
    });
  });

  group('status bar overlay style', () {
    for (final Brightness brightness in Brightness.values) {
      test(
        '${brightness.name}: transparent bar, icons contrast the surface',
        () {
          final ThemeData theme = buildTheme(brightness);
          final SystemUiOverlayStyle? style =
              theme.appBarTheme.systemOverlayStyle;

          expect(style, isNotNull);
          expect(style!.statusBarColor, const Color(0x00000000));
          expect(style.statusBarColor!.a, 0);
          final bool isLight = theme.colorScheme.brightness == Brightness.light;
          expect(
            style.statusBarIconBrightness,
            isLight ? Brightness.dark : Brightness.light,
          );
          expect(
            style.statusBarBrightness,
            isLight ? Brightness.light : Brightness.dark,
          );
        },
      );

      test('${brightness.name}: leaves the navigation bar to the system', () {
        final SystemUiOverlayStyle style = buildTheme(brightness)
            .appBarTheme
            .systemOverlayStyle!;

        expect(style.systemNavigationBarColor, isNull);
        expect(style.systemNavigationBarDividerColor, isNull);
        expect(style.systemNavigationBarIconBrightness, isNull);
        expect(style.systemNavigationBarContrastEnforced, isNull);
      });
    }
  });
}
