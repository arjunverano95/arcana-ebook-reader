import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:material_ui/material_ui.dart';

/// A setting a renderer can apply.
enum ReaderControl { fontSize, lineHeight, margins, typeface, theme }

/// What an adapter can do, so the shell shows only the controls that work.
@immutable
class ReaderCapabilities {
  const ReaderCapabilities({
    required this.controls,
    required this.themeCoversPage,
  });

  /// The settings the renderer applies.
  final Set<ReaderControl> controls;

  /// Whether the renderer paints the whole page in the reader theme. When it
  /// doesn't, the shell paints behind it.
  final bool themeCoversPage;
}

/// A settled reading position, and the chapter it is in.
@immutable
class ReaderProgress {
  const ReaderProgress({
    required this.position,
    this.chapterTitle,
    this.persist = true,
  });

  final ReadingPosition position;
  final String? chapterTitle;

  /// Whether the shell saves this position. False for a page the viewer
  /// moved to by itself (a resize, a relayout, the window going away): it is
  /// shown, never saved, so the saved place stays the last one the reader
  /// chose.
  final bool persist;
}

/// One line of the table of contents.
@immutable
class ContentsEntry {
  const ContentsEntry({
    required this.title,
    required this.target,
    this.children = const <ContentsEntry>[],
  });

  final String title;

  /// Where the entry goes, as an argument to [ReaderAdapter.goTo].
  final ReadingPosition target;
  final List<ContentsEntry> children;
}

/// A failure to load or show the book.
@immutable
class ReaderLoadError {
  const ReaderLoadError(this.message, [this.cause]);

  /// For the log. The UI shows a fixed line, never this.
  final String message;
  final Object? cause;
}

/// A tap on the page, in normalised 0..1 coordinates of the renderer.
@immutable
class ReaderTap {
  const ReaderTap(this.x, this.y);

  final double x;
  final double y;
}

/// An extra entry an adapter adds to the reader's overflow menu.
@immutable
class ReaderAction {
  const ReaderAction({
    required this.label,
    required this.onSelected,
    this.icon,
  });

  final String label;
  final VoidCallback onSelected;
  final IconData? icon;
}

/// The seam between the reader shell and a renderer (EPUB, or a page-based
/// one). The shell draws the chrome, saves positions and handles taps. The
/// adapter draws the book and reports where the reader is.
abstract class ReaderAdapter {
  /// The widget that shows the book. The shell places it and sizes it.
  Widget buildRenderer(BuildContext context);

  /// Settled positions only. An adapter never emits an intermediate step of a
  /// restore (a chapter start on the way to a saved page, say), because the
  /// shell saves every position it gets unless [ReaderProgress.persist] is
  /// false. Nothing is emitted until the restore target is on screen.
  Stream<ReaderProgress> get progress;

  /// Failures to open or show the book. The shell shows its error view.
  Stream<ReaderLoadError> get loadErrors;

  /// Raw taps, in normalised 0..1 coordinates. Swipes, drags and long presses
  /// are already filtered out, and so are taps made while text is selected.
  /// The shell decides what a tap means (turn a page, toggle the chrome).
  Stream<ReaderTap> get taps;

  /// Completes when the first real page is on screen (after any restore), not
  /// when the renderer is merely built.
  Future<void> get ready;

  /// What the renderer can do.
  ReaderCapabilities get capabilities;

  /// Extra overflow-menu entries this renderer adds.
  List<ReaderAction> get extraActions;

  /// Moves to [position].
  Future<void> goTo(ReadingPosition position);

  /// Turns to the next page.
  Future<void> next();

  /// Turns to the previous page.
  Future<void> previous();

  /// The table of contents. An empty list means the book has none, and the
  /// shell shows no Contents control.
  Future<List<ContentsEntry>> contents();

  /// Applies [settings] to the renderer.
  Future<void> applySettings(ReadingSettings settings);

  /// Releases the streams and anything else the adapter holds.
  void dispose();
}
