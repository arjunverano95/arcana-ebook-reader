import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// What the reader is told to look like. Z4 extends it with the font size, line
/// height, margins and typeface.
@immutable
class ReadingSettings {
  const ReadingSettings({required this.theme});

  /// The reader theme for [brightness]: dark for dark, light for light.
  factory ReadingSettings.forBrightness(Brightness brightness) {
    return ReadingSettings(
      theme: brightness == Brightness.dark
          ? ReaderThemeKind.dark
          : ReaderThemeKind.light,
    );
  }

  final ReaderThemeKind theme;

  @override
  bool operator ==(Object other) {
    return other is ReadingSettings && other.theme == theme;
  }

  @override
  int get hashCode => theme.hashCode;
}
