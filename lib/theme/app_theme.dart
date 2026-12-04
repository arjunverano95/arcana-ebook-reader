import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The brand seed (navy). The one hex that drives the app colour scheme.
const Color kSeed = Color(0xFF203050);

ColorScheme _scheme(Brightness brightness) {
  return ColorScheme.fromSeed(
    seedColor: kSeed,
    brightness: brightness,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
  );
}

TextTheme _textTheme(TextTheme base) {
  // ThemeData's own textTheme carries colours only; the M3 sizes arrive when
  // MaterialApp localises it. Merging the geometry here puts them in the theme.
  final TextTheme sized = Typography.englishLike2021.merge(base);
  return sized.copyWith(
    titleMedium: sized.titleMedium!.copyWith(fontWeight: FontWeight.w600),
    labelSmall: sized.labelSmall!.copyWith(fontSize: 12, height: 16 / 12),
  );
}

/// A transparent status bar whose icons contrast with a [brightness] surface.
/// The navigation-bar fields stay null, so the system keeps its own.
SystemUiOverlayStyle _statusBarStyle(Brightness brightness) {
  final bool isLight = brightness == Brightness.light;
  return SystemUiOverlayStyle(
    statusBarColor: const Color(0x00000000),
    statusBarIconBrightness: isLight ? Brightness.dark : Brightness.light,
    statusBarBrightness: isLight ? Brightness.light : Brightness.dark,
  );
}

/// Builds the app theme for [brightness]. Both brightnesses come from the
/// same seed, so one surface ladder serves light and dark.
ThemeData buildTheme(Brightness brightness) {
  final ColorScheme scheme = _scheme(brightness);
  final ThemeData base = ThemeData(colorScheme: scheme, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    textTheme: _textTheme(base.textTheme),
    visualDensity: VisualDensity.standard,
    appBarTheme: AppBarTheme(systemOverlayStyle: _statusBarStyle(brightness)),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogThemeData(backgroundColor: scheme.surfaceContainerHigh),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainer,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    extensions: const <ThemeExtension<dynamic>>[Spacing(), ReaderPalettes()],
  );
}

/// The 4 / 8 / 12 / 16 / 24 / 32 / 48 spacing ladder, carried with the theme.
@immutable
class Spacing extends ThemeExtension<Spacing> {
  const Spacing({
    this.xxs = 4,
    this.xs = 8,
    this.sm = 12,
    this.md = 16,
    this.lg = 24,
    this.xl = 32,
    this.xxl = 48,
  });

  final double xxs;
  final double xs;
  final double sm;
  final double md;
  final double lg;
  final double xl;
  final double xxl;

  @override
  Spacing copyWith({
    double? xxs,
    double? xs,
    double? sm,
    double? md,
    double? lg,
    double? xl,
    double? xxl,
  }) {
    return Spacing(
      xxs: xxs ?? this.xxs,
      xs: xs ?? this.xs,
      sm: sm ?? this.sm,
      md: md ?? this.md,
      lg: lg ?? this.lg,
      xl: xl ?? this.xl,
      xxl: xxl ?? this.xxl,
    );
  }

  @override
  Spacing lerp(ThemeExtension<Spacing>? other, double t) => this;
}

extension SpacingX on BuildContext {
  Spacing get space => Theme.of(this).extension<Spacing>()!;
}

/// The reader's own themes. The reader picks one, whatever the app brightness.
enum ReaderThemeKind { light, sepia, dark }

/// The colours of one reader theme: the page, its text and its muted text.
@immutable
class ReaderPalette {
  const ReaderPalette({
    required this.page,
    required this.text,
    required this.muted,
  });

  final Color page;
  final Color text;
  final Color muted;
}

/// The three reader palettes. They are constants, so the same instance is
/// registered in the light and the dark app theme.
@immutable
class ReaderPalettes extends ThemeExtension<ReaderPalettes> {
  const ReaderPalettes({
    this.light = const ReaderPalette(
      page: Color(0xFFFFFFFF),
      text: Color(0xFF1B1B1F),
      muted: Color(0xFF5E5E66),
    ),
    this.sepia = const ReaderPalette(
      page: Color(0xFFF4E9DC),
      text: Color(0xFF3D2E1E),
      muted: Color(0xFF6B5A45),
    ),
    this.dark = const ReaderPalette(
      page: Color(0xFF121212),
      text: Color(0xFFE3E3E3),
      muted: Color(0xFFA8A8A8),
    ),
  });

  final ReaderPalette light;
  final ReaderPalette sepia;
  final ReaderPalette dark;

  ReaderPalette paletteFor(ReaderThemeKind kind) {
    return switch (kind) {
      ReaderThemeKind.light => light,
      ReaderThemeKind.sepia => sepia,
      ReaderThemeKind.dark => dark,
    };
  }

  @override
  ReaderPalettes copyWith({
    ReaderPalette? light,
    ReaderPalette? sepia,
    ReaderPalette? dark,
  }) {
    return ReaderPalettes(
      light: light ?? this.light,
      sepia: sepia ?? this.sepia,
      dark: dark ?? this.dark,
    );
  }

  @override
  ReaderPalettes lerp(ThemeExtension<ReaderPalettes>? other, double t) => this;
}
