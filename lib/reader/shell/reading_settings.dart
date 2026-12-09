import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// Which typeface the reader sets the text in.
enum ReaderTypeface {
  /// The book's own typeface.
  book,

  /// A serif face.
  serif,

  /// A sans-serif face.
  sans,
}

/// What the reader is told to look like: the theme, font size, line height,
/// margins and typeface.
///
/// Every field has a default, so `ReadingSettings(theme: ...)` still works.
/// The theme follows the app's brightness until the user picks one.
@immutable
class ReadingSettings {
  const ReadingSettings({
    required this.theme,
    this.fontSize = defaultFontSize,
    this.lineHeight = defaultLineHeight,
    this.margin = defaultMargin,
    this.typeface = ReaderTypeface.book,
    this.themeFollowsApp = true,
  });

  /// The reader theme for [brightness]: dark for dark, light for light. Every
  /// other field is at its default and the theme follows the app.
  factory ReadingSettings.forBrightness(Brightness brightness) {
    return ReadingSettings(
      theme: brightness == Brightness.dark
          ? ReaderThemeKind.dark
          : ReaderThemeKind.light,
    );
  }

  /// [forBrightness] with the font size taken from the system text scale: the
  /// step nearest to 18 px scaled by [textScaler].
  factory ReadingSettings.defaults({
    required Brightness brightness,
    required TextScaler textScaler,
  }) {
    return ReadingSettings.forBrightness(brightness).copyWith(
      fontSize: nearestFontSize(textScaler.scale(defaultFontSize.toDouble())),
    );
  }

  /// Reads settings saved by [toJson]. Never throws: a value that is not a
  /// map gives [forBrightness], and a field that is missing, mistyped or
  /// unknown gives its default. A number off the ladder snaps to the nearest
  /// step, ties going up.
  static ReadingSettings fromJson(
    Object? json, {
    required Brightness brightness,
  }) {
    final ReadingSettings base = ReadingSettings.forBrightness(brightness);
    if (json is! Map) return base;

    final Object? rawSize = json['fontSize'];
    final Object? rawLineHeight = json['lineHeight'];
    final Object? rawMargin = json['margin'];
    final Object? rawTypeface = json['typeface'];
    final Object? rawTheme = json['theme'];

    ReaderThemeKind? picked;
    if (rawTheme is String) {
      for (final ReaderThemeKind kind in ReaderThemeKind.values) {
        if (kind.name == rawTheme) picked = kind;
      }
    }
    ReaderTypeface typeface = base.typeface;
    if (rawTypeface is String) {
      for (final ReaderTypeface kind in ReaderTypeface.values) {
        if (kind.name == rawTypeface) typeface = kind;
      }
    }

    return ReadingSettings(
      theme: picked ?? base.theme,
      fontSize: rawSize is num && rawSize.isFinite
          ? nearestFontSize(rawSize.toDouble())
          : base.fontSize,
      lineHeight: rawLineHeight is num && rawLineHeight.isFinite
          ? _nearest<double>(lineHeights, rawLineHeight.toDouble())
          : base.lineHeight,
      margin: rawMargin is num && rawMargin.isFinite
          ? _nearest<int>(margins, rawMargin.toDouble())
          : base.margin,
      typeface: typeface,
      themeFollowsApp: picked == null,
    );
  }

  /// The font size, in CSS px, when the user has not chosen one.
  static const int defaultFontSize = 18;

  /// The line height when the user has not chosen one.
  static const double defaultLineHeight = 1.6;

  /// The margin, in px, when the user has not chosen one.
  static const int defaultMargin = 24;

  /// The font sizes the reader offers, in CSS px.
  static const List<int> fontSizes = <int>[14, 16, 18, 20, 22, 25, 28];

  /// The line heights the reader offers.
  static const List<double> lineHeights = <double>[1.4, 1.6, 1.8];

  /// The margins the reader offers, in px.
  static const List<int> margins = <int>[16, 24, 32];

  /// The font size step nearest to [px]. A tie goes to the larger step, and
  /// the result stays within 14 to 28.
  static int nearestFontSize(double px) => _nearest<int>(fontSizes, px);

  /// The entry of [steps], which must be ascending, nearest to [value]. A tie
  /// goes to the larger entry.
  static T _nearest<T extends num>(List<T> steps, double value) {
    T best = steps.first;
    double bestDistance = (steps.first - value).abs();
    for (final T step in steps.skip(1)) {
      final double distance = (step - value).abs();
      if (distance <= bestDistance) {
        best = step;
        bestDistance = distance;
      }
    }
    return best;
  }

  final ReaderThemeKind theme;

  /// The font size, in CSS px.
  final int fontSize;

  /// The line height, as a multiple of the font size.
  final double lineHeight;

  /// The margin around the text, in px.
  final int margin;

  /// The typeface the text is set in.
  final ReaderTypeface typeface;

  /// True until the user picks a theme: while true the theme tracks the app's
  /// brightness.
  final bool themeFollowsApp;

  /// A copy with the theme for [brightness] when the theme follows the app,
  /// otherwise this.
  ReadingSettings withBrightness(Brightness brightness) {
    if (!themeFollowsApp) return this;
    return copyWith(theme: ReadingSettings.forBrightness(brightness).theme);
  }

  ReadingSettings copyWith({
    ReaderThemeKind? theme,
    int? fontSize,
    double? lineHeight,
    int? margin,
    ReaderTypeface? typeface,
    bool? themeFollowsApp,
  }) {
    return ReadingSettings(
      theme: theme ?? this.theme,
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      margin: margin ?? this.margin,
      typeface: typeface ?? this.typeface,
      themeFollowsApp: themeFollowsApp ?? this.themeFollowsApp,
    );
  }

  /// True when [other] lays the text out the same way: font size, line
  /// height, margin and typeface. The theme does not change the layout.
  bool sameLayout(ReadingSettings other) {
    return other.fontSize == fontSize &&
        other.lineHeight == lineHeight &&
        other.margin == margin &&
        other.typeface == typeface;
  }

  /// The settings as a JSON-encodable map. The theme is null while it follows
  /// the app.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'fontSize': fontSize,
      'lineHeight': lineHeight,
      'margin': margin,
      'typeface': typeface.name,
      'theme': themeFollowsApp ? null : theme.name,
    };
  }

  @override
  bool operator ==(Object other) {
    return other is ReadingSettings &&
        other.theme == theme &&
        other.fontSize == fontSize &&
        other.lineHeight == lineHeight &&
        other.margin == margin &&
        other.typeface == typeface &&
        other.themeFollowsApp == themeFollowsApp;
  }

  @override
  int get hashCode => Object.hash(
    theme,
    fontSize,
    lineHeight,
    margin,
    typeface,
    themeFollowsApp,
  );
}
