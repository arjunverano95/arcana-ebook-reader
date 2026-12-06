import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

final Map<ReaderThemeKind, ThemeData> _pageThemes =
    <ReaderThemeKind, ThemeData>{};

/// The theme of a page set in the reader theme [kind], for the chrome and the
/// reading settings sheet to follow the page.
///
/// It starts from [buildTheme] (so the component themes, the status-bar style
/// and the extensions come with it) at the page's brightness: Light and Sepia
/// are light, Dark is dark. The surface and the text colours come from the
/// palette, and the container ladder is the page with a little of the text
/// colour blended in, rising from the page itself at the lowest step.
ThemeData readerPageTheme(ReaderThemeKind kind) {
  return _pageThemes.putIfAbsent(kind, () => _buildPageTheme(kind));
}

ThemeData _buildPageTheme(ReaderThemeKind kind) {
  final Brightness brightness = kind == ReaderThemeKind.dark
      ? Brightness.dark
      : Brightness.light;
  final ThemeData base = buildTheme(brightness);
  final ReaderPalette palette = base
      .extension<ReaderPalettes>()!
      .paletteFor(kind);
  Color blend(double t) => Color.lerp(palette.page, palette.text, t)!;

  final ColorScheme scheme = base.colorScheme.copyWith(
    surface: palette.page,
    onSurface: palette.text,
    onSurfaceVariant: palette.muted,
    surfaceContainerLowest: blend(0),
    surfaceContainerLow: blend(0.03),
    surfaceContainer: blend(0.06),
    surfaceContainerHigh: blend(0.09),
    surfaceContainerHighest: blend(0.13),
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: palette.page,
    textTheme: base.textTheme.apply(
      bodyColor: palette.text,
      displayColor: palette.text,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainer,
    ),
  );
}

/// Opens the reading settings sheet over the page, with a transparent barrier
/// so the page shows each change as it is made.
///
/// The sheet shows the rows of [controls] only, and keeps its own copy of
/// [settings]: each change updates it at once and is passed to [onChanged].
/// The sheet follows the page theme, including after a theme pick inside it.
Future<void> showReadingSettingsSheet(
  BuildContext context, {
  required ReadingSettings settings,
  required Set<ReaderControl> controls,
  required ValueChanged<ReadingSettings> onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // The route captures the theme when it is pushed, so the sheet paints its
    // own surface under the page theme of its current settings.
    backgroundColor: Colors.transparent,
    barrierColor: Colors.transparent,
    elevation: 0,
    builder: (BuildContext sheetContext) => ReadingSettingsSheet(
      settings: settings,
      controls: controls,
      onChanged: onChanged,
    ),
  );
}

/// The body of the reading settings sheet. [showReadingSettingsSheet] is the
/// way to open it.
class ReadingSettingsSheet extends StatefulWidget {
  const ReadingSettingsSheet({
    super.key,
    required this.settings,
    required this.controls,
    required this.onChanged,
  });

  final ReadingSettings settings;
  final Set<ReaderControl> controls;
  final ValueChanged<ReadingSettings> onChanged;

  @override
  State<ReadingSettingsSheet> createState() => _ReadingSettingsSheetState();
}

class _ReadingSettingsSheetState extends State<ReadingSettingsSheet> {
  late ReadingSettings _settings = widget.settings;

  void _update(ReadingSettings next) {
    if (next == _settings) return;
    setState(() => _settings = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: readerPageTheme(_settings.theme),
      child: Builder(builder: _buildSurface),
    );
  }

  Widget _buildSurface(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Spacing space = context.space;
    final Set<ReaderControl> controls = widget.controls;

    final List<Widget> rows = <Widget>[
      if (controls.contains(ReaderControl.fontSize))
        _FontSizeRow(
          fontSize: _settings.fontSize,
          onChanged: (int size) => _update(_settings.copyWith(fontSize: size)),
        ),
      if (controls.contains(ReaderControl.theme))
        _ThemeRow(
          selected: _settings.theme,
          onPicked: (ReaderThemeKind kind) => _update(
            _settings.copyWith(theme: kind, themeFollowsApp: false),
          ),
        ),
      if (controls.contains(ReaderControl.lineHeight))
        _SegmentedRow<double>(
          label: 'Line spacing',
          segments: <_Choice<double>>[
            for (final double value in ReadingSettings.lineHeights)
              _Choice<double>(value, '$value'),
          ],
          selected: _settings.lineHeight,
          onChanged: (double value) =>
              _update(_settings.copyWith(lineHeight: value)),
        ),
      if (controls.contains(ReaderControl.margins))
        _SegmentedRow<int>(
          label: 'Margins',
          segments: const <_Choice<int>>[
            _Choice<int>(16, 'Narrow'),
            _Choice<int>(24, 'Medium'),
            _Choice<int>(32, 'Wide'),
          ],
          selected: _settings.margin,
          onChanged: (int value) => _update(_settings.copyWith(margin: value)),
        ),
      if (controls.contains(ReaderControl.typeface))
        _SegmentedRow<ReaderTypeface>(
          label: 'Typeface',
          segments: const <_Choice<ReaderTypeface>>[
            _Choice<ReaderTypeface>(ReaderTypeface.book, 'Original'),
            _Choice<ReaderTypeface>(
              ReaderTypeface.serif,
              'Serif',
              fontFamily: 'serif',
            ),
            _Choice<ReaderTypeface>(
              ReaderTypeface.sans,
              'Sans',
              fontFamily: 'sans-serif',
            ),
          ],
          selected: _settings.typeface,
          onChanged: (ReaderTypeface value) =>
              _update(_settings.copyWith(typeface: value)),
        ),
    ];

    return Material(
      key: const Key('reading-settings-sheet'),
      color: scheme.surfaceContainer,
      elevation: 3,
      shadowColor: Colors.black,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                key: const Key('reading-settings-handle'),
                margin: EdgeInsets.symmetric(vertical: space.sm),
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(space.md, 0, space.md, space.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (int i = 0; i < rows.length; i++) ...<Widget>[
                      if (i > 0) SizedBox(height: space.md),
                      rows[i],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A row's label, two type steps below the font size value.
class _RowLabel extends StatelessWidget {
  const _RowLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: context.space.xs),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// The lead: A- and A+ either side of the current size, on a raised pill.
class _FontSizeRow extends StatelessWidget {
  const _FontSizeRow({required this.fontSize, required this.onChanged});

  final int fontSize;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    const List<int> sizes = ReadingSettings.fontSizes;
    final int index = sizes.indexOf(ReadingSettings.nearestFontSize(
      fontSize.toDouble(),
    ));
    final ButtonStyle buttonStyle = IconButton.styleFrom(
      fixedSize: const Size.square(48),
      minimumSize: const Size.square(48),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _RowLabel('Font size'),
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(40),
          ),
          child: Padding(
            padding: EdgeInsets.all(space.xs),
            child: Row(
              children: <Widget>[
                IconButton.filledTonal(
                  tooltip: 'Smaller text',
                  style: buttonStyle,
                  icon: const Icon(Icons.text_decrease),
                  onPressed: index > 0
                      ? () => onChanged(sizes[index - 1])
                      : null,
                ),
                Expanded(
                  child: Semantics(
                    label: 'Font size $fontSize',
                    excludeSemantics: true,
                    child: Text(
                      '${sizes[index]}',
                      key: const Key('font-size-value'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Larger text',
                  style: buttonStyle,
                  icon: const Icon(Icons.text_increase),
                  onPressed: index < sizes.length - 1
                      ? () => onChanged(sizes[index + 1])
                      : null,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ThemeRow extends StatelessWidget {
  const _ThemeRow({required this.selected, required this.onPicked});

  final ReaderThemeKind selected;
  final ValueChanged<ReaderThemeKind> onPicked;

  static const Map<ReaderThemeKind, String> _names =
      <ReaderThemeKind, String>{
        ReaderThemeKind.light: 'Light',
        ReaderThemeKind.sepia: 'Sepia',
        ReaderThemeKind.dark: 'Dark',
      };

  @override
  Widget build(BuildContext context) {
    final Spacing space = context.space;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _RowLabel('Theme'),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (final ReaderThemeKind kind in ReaderThemeKind.values) ...<Widget>[
              if (kind != ReaderThemeKind.values.first)
                SizedBox(width: space.xs),
              Expanded(
                child: _Swatch(
                  kind: kind,
                  label: _names[kind]!,
                  selected: kind == selected,
                  onTap: () => onPicked(kind),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// One theme: its page colour with "Aa" in its text colour, a check mark and a
/// ring when picked, and its name beneath.
class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.kind,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final ReaderThemeKind kind;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    final ReaderPalette palette = theme
        .extension<ReaderPalettes>()!
        .paletteFor(kind);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Column(
        children: <Widget>[
          Material(
            key: Key('theme-swatch-${kind.name}'),
            color: palette.page,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: selected
                  ? BorderSide(color: theme.colorScheme.primary, width: 3)
                  : BorderSide(color: theme.colorScheme.outline),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(space.xs),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            'Aa',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: palette.text,
                            ),
                          ),
                          if (selected) ...<Widget>[
                            SizedBox(width: space.xxs),
                            Icon(
                              Icons.check,
                              size: 20,
                              color: palette.text,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(height: space.xxs),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

/// One segment of a [_SegmentedRow]: the value, its label, and an optional
/// device font family to set the label in.
class _Choice<T> {
  const _Choice(this.value, this.label, {this.fontFamily});

  final T value;
  final String label;
  final String? fontFamily;
}

class _SegmentedRow<T> extends StatelessWidget {
  const _SegmentedRow({
    required this.label,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final List<_Choice<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _RowLabel(label),
        SegmentedButton<T>(
          expandedInsets: EdgeInsets.zero,
          segments: <ButtonSegment<T>>[
            for (final _Choice<T> choice in segments)
              ButtonSegment<T>(
                value: choice.value,
                label: Text(
                  choice.label,
                  style: choice.fontFamily == null
                      ? null
                      : TextStyle(fontFamily: choice.fontFamily),
                ),
              ),
          ],
          selected: <T>{selected},
          onSelectionChanged: (Set<T> next) => onChanged(next.first),
        ),
      ],
    );
  }
}
