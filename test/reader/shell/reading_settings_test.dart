import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
  });
}
