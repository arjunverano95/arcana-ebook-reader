import 'package:arcana_ebook_reader/main.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('initialOverlayStyle (R8)', () {
    // (saved mode, platform brightness, brightness it resolves to, icons)
    final List<(ThemeMode, Brightness, Brightness, Brightness)>
    cases = <(ThemeMode, Brightness, Brightness, Brightness)>[
      (ThemeMode.dark, Brightness.light, Brightness.dark, Brightness.light),
      (ThemeMode.light, Brightness.dark, Brightness.light, Brightness.dark),
      (ThemeMode.system, Brightness.dark, Brightness.dark, Brightness.light),
      (ThemeMode.system, Brightness.light, Brightness.light, Brightness.dark),
      (ThemeMode.dark, Brightness.dark, Brightness.dark, Brightness.light),
      (ThemeMode.light, Brightness.light, Brightness.light, Brightness.dark),
    ];

    for (final (
          ThemeMode mode,
          Brightness platform,
          Brightness resolved,
          Brightness icons,
        )
        in cases) {
      test('${mode.name} on a ${platform.name} platform gives '
          '${icons.name} icons', () {
        final SystemUiOverlayStyle style = initialOverlayStyle(mode, platform);

        expect(style.statusBarIconBrightness, icons);
        expect(style, buildTheme(resolved).appBarTheme.systemOverlayStyle);
      });
    }
  });
}
