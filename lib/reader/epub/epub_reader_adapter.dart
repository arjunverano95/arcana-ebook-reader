import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:arcana_ebook_reader/reader/epub/epub_reader_screen.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:material_ui/material_ui.dart';

/// Moves the EPUB viewer. The adapter drives the viewer only through this, so
/// its tests run without a WebView.
abstract class EpubNavigator {
  /// Shows [target]: a CFI, a spine href, or a spine index such as `"0"`.
  void display(String target);

  void next();

  void previous();

  /// Shows the page at [progress] (0..1) of the book. Needs the locations.
  void toProgressPercentage(double progress);

  /// Clears the selected text.
  void clearSelection();

  Future<void> updateTheme(EpubTheme theme);

  /// Lays the views out again. After an [updateTheme] that changes the
  /// layout, paginated views don't widen by themselves, so the pages past
  /// their old width can't be reached; this re-expands them. It reports no
  /// relocation.
  Future<void> relayout();

  /// Clears the views and renders them again with only the current rules.
  /// [updateTheme] appends rules and never removes one, so a rule dropped
  /// from the theme stays in the sections already rendered until this runs.
  /// epub.js then shows its own location start again: one relocation.
  Future<void> rerender();

  /// The text between [startCfi] and [endCfi], or null when the viewer gives
  /// none. A layout change's re-anchor asks for the text from its anchor to
  /// the end of the page it landed on. An anchor at or past the page's end
  /// gives a collapsed range, and so `''`. Images are left out, so a range
  /// that holds only an image reads as whitespace, not `''`.
  Future<String?> textBetween(String startCfi, String endCfi);
}

/// The [EpubNavigator] over the viewer's [EpubController].
class EpubControllerNavigator implements EpubNavigator {
  const EpubControllerNavigator(this._controller);

  final EpubController _controller;

  @override
  void display(String target) => _controller.display(cfi: target);

  @override
  void next() => _controller.next();

  @override
  void previous() => _controller.prev();

  @override
  void toProgressPercentage(double progress) =>
      _controller.toProgressPercentage(progress);

  @override
  void clearSelection() => _controller.clearSelection();

  @override
  Future<void> updateTheme(EpubTheme theme) =>
      _controller.updateTheme(theme: theme);

  /// Sets the spread the screen already uses ([EpubSpread.auto], the
  /// [EpubDisplaySettings] default), which makes epub.js update the layout
  /// and expand every view.
  @override
  Future<void> relayout() => _controller.setSpread(spread: EpubSpread.auto);

  /// Sets the flow the screen already uses ([EpubFlow.paginated]), which
  /// makes epub.js clear the views and display its location again.
  @override
  Future<void> rerender() => _controller.setFlow(flow: EpubFlow.paginated);

  @override
  Future<String?> textBetween(String startCfi, String endCfi) async =>
      (await _controller.extractText(startCfi: startCfi, endCfi: endCfi)).text;
}

/// The CSS the reader adds to every section, as the viewer's `customCss`: a
/// map of selector to declarations.
///
/// Every value is `!important`, so the page and text colours, font size, line
/// height and typeface beat the book's own CSS on `html`, `body` and the
/// common text blocks. [ReaderTypeface.book] sets no font family.
///
/// The margin rule is always there, at 0 px when the inset is 0, so a margin
/// change never drops a rule. epub.js already pads `body` by half its column
/// gap (`floor(width / 12)`, less one when odd), so the inset on `body`'s
/// children is the margin less that half, and never below 0. With an unknown
/// [pageWidth] (0) there is no gap.
@visibleForTesting
Map<String, dynamic> readerCss(
  ReadingSettings settings,
  ReaderPalette palette,
  double pageWidth,
) {
  String hex(Color color) =>
      '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  final int section = pageWidth.isFinite && pageWidth > 0
      ? (pageWidth / 12).floor()
      : 0;
  final int gap = section.isEven ? section : section - 1;
  final int inset = math.max(0, settings.margin - gap ~/ 2);
  final double lineHeight = settings.lineHeight;
  final String lineHeightCss = lineHeight == lineHeight.truncateToDouble()
      ? lineHeight.toInt().toString()
      : lineHeight.toString();
  final String? family = switch (settings.typeface) {
    ReaderTypeface.book => null,
    ReaderTypeface.serif => 'serif',
    ReaderTypeface.sans => 'sans-serif',
  };
  final Map<String, String> page = <String, String>{
    'background-color': '${hex(palette.page)} !important',
    'color': '${hex(palette.text)} !important',
    'font-size': '${settings.fontSize}px !important',
  };
  return <String, dynamic>{
    'html': page,
    'body': <String, String>{...page},
    'body, p, li, div, dt, dd, blockquote': <String, String>{
      'line-height': '$lineHeightCss !important',
      if (family != null) 'font-family': '$family !important',
    },
    'body > *': <String, String>{
      'padding-left': '${inset}px !important',
      'padding-right': '${inset}px !important',
    },
  };
}

/// How a saved position is restored, from the most precise to the least.
enum RestoreKind {
  /// Open at the saved CFI.
  cfi,

  /// Open at the chapter's href, then step to the saved page in it.
  href,

  /// Open at the start, then jump to the saved fraction of the book once the
  /// locations exist.
  progress,

  /// Open at the start.
  start,
}

/// Where the reader opens, and how it gets back to a saved position.
@immutable
class RestorePlan {
  const RestorePlan({
    required this.kind,
    this.cfi,
    this.href,
    this.progression,
    this.totalProgression,
  });

  final RestoreKind kind;
  final String? cfi;

  /// The chapter, for the href step and the stale-CFI check.
  final String? href;

  /// How far through the chapter, 0..1.
  final double? progression;

  /// How far through the book, 0..1.
  final double? totalProgression;

  /// What the viewer opens at: the CFI, or the href (the viewer's display
  /// takes either). Null opens the start.
  String? get initialTarget => switch (kind) {
    RestoreKind.cfi => cfi,
    RestoreKind.href => href,
    RestoreKind.progress || RestoreKind.start => null,
  };
}

/// The restore plan for [position]: its CFI, else its href and progression,
/// else its fraction of the book, else the start. A missing position (a new
/// book, or an old `{progress}` row, which decodes to null) opens at the
/// start, and so does a position that isn't an EPUB one.
RestorePlan planRestore(ReadingPosition? position) {
  if (position == null || position.kind != ReadingPositionKind.epub) {
    return const RestorePlan(kind: RestoreKind.start);
  }
  final String? cfi = position.cfi;
  final String? href = position.href;
  if (cfi != null && cfi.isNotEmpty) {
    return RestorePlan(
      kind: RestoreKind.cfi,
      cfi: cfi,
      href: href,
      progression: position.progression,
    );
  }
  if (href != null && href.isNotEmpty) {
    return RestorePlan(
      kind: RestoreKind.href,
      href: href,
      progression: position.progression,
    );
  }
  final double? total = position.totalProgression;
  if (total != null) {
    return RestorePlan(kind: RestoreKind.progress, totalProgression: total);
  }
  return const RestorePlan(kind: RestoreKind.start);
}

/// Progress through a chapter at screen page [page] of [pageCount]:
/// `(page − 1) / (pageCount − 1)`, 0 for a chapter of one page, and null when
/// either is unknown. Restoring steps `round(progression × (pageCount − 1))`
/// pages, so saving and restoring use the same scale.
double? chapterProgression(int? page, int? pageCount) {
  if (page == null || pageCount == null) return null;
  if (pageCount <= 1) return 0;
  return ((page - 1) / (pageCount - 1)).clamp(0.0, 1.0);
}

/// The 1-based page that [progression] points at in a chapter of [pageCount]
/// pages, capped at the last page.
int _pageFor(double? progression, int? pageCount) {
  if (progression == null || pageCount == null || pageCount <= 1) return 1;
  final int steps = (progression.clamp(0.0, 1.0) * (pageCount - 1)).round();
  return 1 + (steps > pageCount - 1 ? pageCount - 1 : steps);
}

/// [href] without its `#fragment`, percent-decoded, so a TOC href and a spine
/// href for the same file compare equal.
String _hrefPath(String href) {
  final int hash = href.indexOf('#');
  final String path = hash < 0 ? href : href.substring(0, hash);
  try {
    return Uri.decodeFull(path);
  } on ArgumentError {
    return path;
  } on FormatException {
    return path;
  }
}

Iterable<EpubChapter> _depthFirst(List<EpubChapter> chapters) sync* {
  for (final EpubChapter chapter in chapters) {
    yield chapter;
    yield* _depthFirst(chapter.subitems);
  }
}

/// A touch-down: where, when, and whether text was selected then.
typedef _Touch = ({double x, double y, DateTime at, bool inSelection});

/// Where the adapter is in a restore, or a [ReaderAdapter.goTo].
enum _Phase {
  /// Showing a CFI or the start. The first relocation settles, unless it
  /// shows a stale CFI, or a CFI that landed on the page before the saved one.
  target,

  /// Stepped one page on from a CFI that showed the page before. Waiting for
  /// that page.
  probe,

  /// The next page wasn't the saved one, so the CFI was inside the page first
  /// shown. Stepped back, and waiting for that page.
  probeBack,

  /// Showing a chapter's href. Waiting for the first relocation in it.
  chapter,

  /// Stepping one page at a time toward the target page of the chapter.
  stepping,

  /// Waiting for the locations before jumping to a fraction of the book.
  locations,

  /// Jumped to a fraction. The next relocation built with locations settles.
  jump,

  /// The target is on screen, or the restore gave up. Relocations are
  /// emitted, unless the restore landed off its target and the reader hasn't
  /// acted since.
  settled,
}

/// The [ReaderAdapter] for EPUB books, over the vendored `EpubViewer`.
///
/// It restores the saved position, and emits nothing (and doesn't complete
/// [ready]) until that position is on screen or [restoreTimeout] passes, so
/// the steps on the way never reach the shell's saver. After that it emits
/// each position the viewer reports once the book's locations exist. A page
/// the viewer moved to by itself, with no page turn, touch or re-anchor step
/// just before it, is emitted to be shown and not saved (see
/// [ReaderProgress.persist]).
///
/// An open that lands anywhere but the saved position (a fallback to the
/// href or the start, a display error in the probe, or the timeout) emits
/// nothing until the reader acts: a page turn, a goTo, or a touch. So the
/// saver keeps the saved place, and an open that never shows a page saves
/// nothing.
///
/// The renderer calls the public `handle*` methods for the viewer's
/// callbacks; the tests call them directly.
class EpubReaderAdapter implements ReaderAdapter {
  EpubReaderAdapter({
    required this.file,
    ReadingPosition? initial,
    EpubController? controller,
    EpubNavigator? navigator,
    this.restoreTimeout = const Duration(seconds: 10),
    this._now = DateTime.now,
  }) : controller = controller ?? EpubController(),
       _initial = initial,
       _openPlan = planRestore(initial) {
    _navigator = navigator ?? EpubControllerNavigator(this.controller);
    _begin(_openPlan, open: true, probe: true);
  }

  /// The book file.
  final File file;

  /// The controller the renderer hands to the viewer.
  final EpubController controller;

  /// How long a restore or a [goTo] may take before the adapter settles
  /// where the reader is. There is one clock per restore: the open's starts
  /// when the renderer is mounted, a goTo's when it is shown, and a fallback
  /// never restarts it.
  final Duration restoreTimeout;

  static const String _start = '0';
  static const double _tapSlop = 0.03;
  static const Duration _tapTime = Duration(milliseconds: 300);
  static const Duration _turnWindow = Duration(milliseconds: 1500);

  final ReadingPosition? _initial;
  final RestorePlan _openPlan;
  final DateTime Function() _now;
  late final EpubNavigator _navigator;

  final StreamController<ReaderProgress> _progress =
      StreamController<ReaderProgress>.broadcast();
  final StreamController<ReaderLoadError> _loadErrors =
      StreamController<ReaderLoadError>.broadcast();
  final StreamController<ReaderTap> _taps =
      StreamController<ReaderTap>.broadcast();
  final Completer<void> _ready = Completer<void>();
  final Completer<void> _chaptersLoaded = Completer<void>();

  late final Future<void> _opened = _ready.future.then(
    (_) => _open ?? Future<void>.value(),
  );

  ReadingSettings? _settings;
  ReaderPalettes _palettes = const ReaderPalettes();
  bool _loaded = false;
  bool _locationsLoaded = false;
  bool _reportedWithLocations = false;
  bool _failed = false;
  bool _disposed = false;

  /// The settings the last renderer was built with.
  ReadingSettings? _rendered;
  double _pageWidth = 0;

  /// The settings the viewer has, and the width their CSS was worked out at.
  ReadingSettings? _sent;
  double _sentWidth = 0;

  /// True while the open or a settings change is going out.
  bool _sending = false;

  /// The place a run of consecutive settings changes keeps. Anything the
  /// reader does clears it.
  ReadingPosition? _anchor;

  /// Set when a restore that probes (the open's, and the open's re-anchor)
  /// settles anywhere but its target. Nothing is emitted while it is set.
  /// Anything the reader does clears it, as it does [_anchor].
  bool _held = false;

  /// The open's settings send and re-anchor, once the first section is on
  /// screen.
  Future<void>? _open;

  /// Completes when the restore or goTo under way settles, the book fails,
  /// or the adapter is disposed.
  Completer<void>? _settleWaiter;

  /// Completes when the page a re-anchor stepped to is reported, the book
  /// fails, or the adapter is disposed.
  Completer<void>? _relocationWaiter;

  /// The start CFI of the page that step left. A repeat of it isn't the new
  /// page.
  String? _steppedFrom;

  // The current restore, or goTo.
  late RestorePlan _plan;
  late _Phase _phase;
  bool _openRun = true;

  // Whether a CFI that shows the page before is probed: the open's restore
  // and the open's re-anchor, never a goTo.
  bool _probeRun = true;
  bool _hrefFallbackUsed = false;
  bool _startFallbackUsed = false;
  String? _targetChapter;
  int _targetPage = 1;
  int _stepFromPage = 0;

  // The start CFI of the page the probe is stepping away from.
  String? _probeFrom;
  Timer? _restoreTimer;

  EpubLocation? _lastLocation;
  List<EpubChapter> _chapters = const <EpubChapter>[];
  String? _lastTitle;
  ReaderProgress? _lastEmitted;

  /// The last position emitted to be saved: the last place the reader chose.
  ReaderProgress? _lastSaved;

  /// The start CFI of the reader's place: the page a restore or goTo settled
  /// on (not one it holds, see [_held]), or the last one emitted to be saved.
  /// A report of it again is saved, whatever caused it.
  String? _place;

  /// When something last asked for a new page: a page turn, a touch, a swipe,
  /// or a re-anchor's step. The first new page reported within [_turnWindow]
  /// of it is saved, and uses it up. Any other new page is one the viewer
  /// moved to by itself, and is only shown.
  DateTime? _cause;

  _Touch? _down;
  final ValueNotifier<bool> _selecting = ValueNotifier<bool>(false);

  /// What the viewer opens at (see [RestorePlan.initialTarget]).
  String? get initialTarget => _openPlan.initialTarget;

  /// Whether text is selected, for the renderer's Back guard.
  ValueListenable<bool> get selecting => _selecting;

  @override
  Widget buildRenderer(BuildContext context) {
    _palettes =
        Theme.of(context).extension<ReaderPalettes>() ?? const ReaderPalettes();
    final ReadingSettings settings = _rendered =
        _settings ?? ReadingSettings.forBrightness(Theme.brightnessOf(context));
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        handlePageWidth(constraints.maxWidth);
        return EpubReaderScreen(adapter: this, theme: _themeFor(settings));
      },
    );
  }

  @override
  Stream<ReaderProgress> get progress => _progress.stream;

  @override
  Stream<ReaderLoadError> get loadErrors => _loadErrors.stream;

  @override
  Stream<ReaderTap> get taps => _taps.stream;

  /// Completes when the restore settles. When the open sent the settings, it
  /// completes only once the open position is back on screen after them, so
  /// the shell's loading layer covers the reflow.
  @override
  Future<void> get ready => _opened;

  @override
  ReaderCapabilities get capabilities => ReaderCapabilities(
    controls: ReaderControl.values.toSet(),
    themeCoversPage: true,
  );

  @override
  List<ReaderAction> get extraActions => const <ReaderAction>[];

  /// Goes to [position] the way a restore does, and emits nothing until it is
  /// on screen. When the target can't be shown, the reader stays where it is.
  @override
  Future<void> goTo(ReadingPosition position) async {
    _anchor = null;
    _held = false;
    _show(position, probe: false);
  }

  /// Shows [position] the way [goTo] does: a target that can't be shown, or
  /// a timeout, leaves the reader where it is. Its clock starts here. With
  /// [probe], a CFI that lands on the page before is probed as the open's
  /// restore does, and a landing off the target holds the emits.
  void _show(ReadingPosition position, {required bool probe}) {
    if (_disposed || _failed) return;
    final RestorePlan plan = planRestore(position);
    _begin(plan, open: false, probe: probe);
    _startTimer();
    switch (plan.kind) {
      case RestoreKind.cfi:
        _navigator.display(plan.cfi!);
      case RestoreKind.href:
        _navigator.display(plan.href!);
      case RestoreKind.progress:
        _tryJump();
      case RestoreKind.start:
        _navigator.display(_start);
    }
  }

  @override
  Future<void> next() async {
    _anchor = null;
    _held = false;
    _cause = _now();
    _navigator.next();
  }

  @override
  Future<void> previous() async {
    _anchor = null;
    _held = false;
    _cause = _now();
    _navigator.previous();
  }

  @override
  Future<List<ContentsEntry>> contents() async {
    await _chaptersLoaded.future;
    return _entries(_chapters);
  }

  List<ContentsEntry> _entries(List<EpubChapter> chapters) {
    return <ContentsEntry>[
      for (final EpubChapter chapter in chapters)
        ContentsEntry(
          title: chapter.title.trim(),
          target: ReadingPosition.epub(href: chapter.href),
          children: _entries(chapter.subitems),
        ),
    ];
  }

  /// Keeps [settings] for the renderer. Before the book loads that is all:
  /// the open sends whatever is current once the first section is on screen.
  /// After that each change goes to the viewer, one at a time and in order.
  @override
  Future<void> applySettings(ReadingSettings settings) async {
    _settings = settings;
    if (_disposed || !_loaded) return;
    _queueSend();
  }

  EpubTheme _themeFor(ReadingSettings settings) {
    final ReaderPalette palette = _palettes.paletteFor(settings.theme);
    return EpubTheme.custom(
      backgroundDecoration: BoxDecoration(color: palette.page),
      foregroundColor: palette.text,
      customCss: readerCss(settings, palette, _pageWidth),
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelTimer();
    if (!_chaptersLoaded.isCompleted) _chaptersLoaded.complete();
    _progress.close();
    _loadErrors.close();
    _taps.close();
    _selecting.dispose();
    // A send waiting on the viewer stops, and sends nothing more.
    _wakeSettleWaiter();
    _wakeRelocationWaiter();
  }

  // The viewer's callbacks.

  /// The renderer is on screen and the viewer starts loading: the restore's
  /// clock starts.
  void handleRendererMounted() {
    if (_disposed || _failed) return;
    if (_phase == _Phase.settled || _restoreTimer != null) return;
    _startTimer();
  }

  /// The viewer's width, from the renderer's layout. The margin's inset is
  /// worked out from it, so once the book has loaded a new width sends the
  /// settings again as a layout change. Before that it is only kept.
  void handlePageWidth(double width) {
    final double known = width.isFinite ? width : 0;
    if (_disposed || known == _pageWidth) return;
    _pageWidth = known;
    // This runs during layout, so the send waits for a microtask.
    if (_loaded) scheduleMicrotask(_queueSend);
  }

  /// A section is on screen. The viewer calls it for every section.
  ///
  /// The first one starts the open. The viewer drops the CSS it was given at
  /// load (it registers the theme again without it before the first section
  /// renders), so the settings go out now, and that changes the layout. Once
  /// the restore settles, the open position is shown again through the
  /// restore's probe (see [_reanchor]), and [ready] waits for that. A restore
  /// that settled off its target (see [_held]) failed to show that position,
  /// and showing it again would only wait again, so it isn't shown.
  void handleEpubLoaded() {
    if (_disposed || _loaded) return;
    _loaded = true;
    final ReadingSettings? settings = _settings ?? _rendered;
    // With nothing to send, the restore alone completes ready.
    if (settings == null) return;
    _sending = true;
    _open = _openWith(settings);
  }

  Future<void> _openWith(ReadingSettings settings) async {
    try {
      await _applyToViewer(settings, keepPlace: false);
      await _ready.future;
      final ReadingPosition? initial = _initial;
      if (initial != null && !_held) await _reanchor(initial, open: true);
    } catch (error, stack) {
      _report(error, stack, 'while opening the book at its place');
    } finally {
      _sending = false;
      // A change made during the open.
      _queueSend();
    }
  }

  /// Sends the newest settings unless a send is under way. That one picks
  /// the newest up when it finishes.
  void _queueSend() {
    if (_sending || !_loaded || _disposed) return;
    _sending = true;
    unawaited(_drain());
  }

  /// Sends one change at a time until the viewer has the newest settings at
  /// the current width. Changes made while one is going out collapse to the
  /// newest.
  Future<void> _drain() async {
    try {
      while (!_disposed) {
        final ReadingSettings? settings = _settings ?? _sent;
        if (settings == null) return;
        if (settings == _sent && _pageWidth == _sentWidth) return;
        await _applyToViewer(settings, keepPlace: true);
      }
    } finally {
      _sending = false;
    }
  }

  /// Sends [settings] to the loaded viewer.
  ///
  /// The theme always goes out. A colour-only change stops there: showing
  /// the start CFI again in the same layout can land a page early. A layout
  /// change (font size, line height, margin, typeface, or the width the
  /// inset was worked out at) also lays the views out again and, with
  /// [keepPlace], re-anchors (see [_reanchor]), so the next change waits for
  /// the anchor's page. Each step's error is reported, and the next step
  /// still runs.
  Future<void> _applyToViewer(
    ReadingSettings settings, {
    required bool keepPlace,
  }) async {
    final ReadingSettings? before = _sent;
    final bool layoutChanged =
        before == null ||
        !before.sameLayout(settings) ||
        _pageWidth != _sentWidth;
    final ReadingPosition? anchor = layoutChanged && keepPlace
        ? (_anchor ??= _here())
        : null;
    _sent = settings;
    _sentWidth = _pageWidth;
    try {
      await _navigator.updateTheme(_themeFor(settings));
    } catch (error, stack) {
      _report(error, stack, 'while applying the reading settings');
    }
    if (!layoutChanged || _disposed) return;
    // Rules are appended and never removed, so a rule left out of the theme
    // stays in the sections already rendered. Only the typeface going back
    // to the book's own leaves one out.
    final bool dropsRule =
        before != null &&
        before.typeface != ReaderTypeface.book &&
        settings.typeface == ReaderTypeface.book;
    try {
      if (dropsRule) {
        await _navigator.rerender();
      } else {
        await _navigator.relayout();
      }
    } catch (error, stack) {
      _report(error, stack, 'while laying out the book again');
    }
    if (anchor == null || _disposed) return;
    try {
      await _reanchor(anchor, open: false);
    } catch (error, stack) {
      _report(error, stack, "while keeping the reader's place");
    }
  }

  /// Shows [anchor] again and waits for it to settle.
  ///
  /// The [open]'s re-anchor shows it the way the open's restore does, with
  /// the probe (see [_showsPageBeforeCfi]), which owns its step: there is no
  /// check after it. A goTo can't land an anchor right that only the probe
  /// does (a paragraph start shown on the page before, with its text on it).
  ///
  /// A layout change's re-anchor shows it through [goTo], then checks that
  /// the page holds the anchor's text. An epub.js page start is mostly the
  /// whitespace before the page's first word, and displaying it again can
  /// land on the page before, which that whitespace ends. The text from the
  /// anchor to the end of the page shown is then `''`, a collapsed range: the
  /// anchor is at or past the page's end. Whitespace alone is not that: the
  /// text read leaves out images, so an anchor on a cover or a picture page
  /// reads as whitespace and stays. So on `''`, unless the page starts at the
  /// anchor, it steps one page on and waits for that page (at most
  /// [restoreTimeout]), so a late report of it is never taken for the next
  /// goTo's page. There is no check when the reader or a newer layout change
  /// has moved on, when the anchor has no CFI, when the page shown isn't in
  /// the anchor's chapter (the goTo fell back), or when it is the chapter's
  /// last.
  Future<void> _reanchor(ReadingPosition anchor, {required bool open}) async {
    if (_disposed || _failed) return;
    final Completer<void> settled = _settleWaiter = Completer<void>();
    try {
      if (open) {
        _show(anchor, probe: true);
      } else {
        await goTo(anchor);
      }
    } finally {
      // goTo clears the anchor; the next change in this run keeps the same
      // one. A touch during the wait clears it again.
      _anchor = anchor;
    }
    await settled.future;
    if (open) return;
    final EpubLocation? location = _lastLocation;
    final String? cfi = anchor.cfi;
    final String? href = anchor.href;
    final String? shown = location?.href;
    if (!_stillAnchoring(anchor) || location == null || cfi == null) return;
    // Another chapter: the goTo fell back to an href or the start.
    if (href == null || shown == null || _hrefPath(shown) != _hrefPath(href)) {
      return;
    }
    final int? page = location.chapterPage;
    final int? pages = location.chapterTotalPages;
    if (page == null || pages == null || page >= pages) return;
    final String? text;
    try {
      text = await _navigator.textBetween(cfi, location.endCfi);
    } catch (error, stack) {
      _report(error, stack, 'while checking where the reader landed');
      return;
    }
    // Only a collapsed range puts the anchor past the page shown.
    if (text == null || text.isNotEmpty || location.startCfi == cfi) return;
    if (!_stillAnchoring(anchor)) return;
    final Completer<void> moved = _relocationWaiter = Completer<void>();
    _steppedFrom = location.startCfi;
    // Not [next], which would clear the anchor. The page it shows is saved.
    _cause = _now();
    _navigator.next();
    await moved.future.timeout(restoreTimeout, onTimeout: () {});
    if (identical(_relocationWaiter, moved)) _relocationWaiter = null;
  }

  /// Whether the re-anchor to [anchor] still owns the page: the book is open,
  /// the reader hasn't moved since it began, and no newer layout change is
  /// waiting (that one re-anchors, and checks, itself). A colour-only change
  /// re-anchors nothing, so it doesn't stop the check.
  bool _stillAnchoring(ReadingPosition anchor) {
    if (_disposed || _failed || !identical(_anchor, anchor)) return false;
    if (_pageWidth != _sentWidth) return false;
    final ReadingSettings? sent = _sent;
    final ReadingSettings? newest = _settings;
    return sent == null || newest == null || newest.sameLayout(sent);
  }

  /// Where the reader is: the last position saved (never a page the viewer
  /// moved to by itself), else the last page the viewer reported, else null.
  ReadingPosition? _here() {
    final ReaderProgress? saved = _lastSaved;
    if (saved != null) return saved.position;
    final EpubLocation? location = _lastLocation;
    if (location == null) return null;
    return ReadingPosition.epub(cfi: location.startCfi, href: location.href);
  }

  /// Wakes a re-anchor, which waits for its goTo to settle.
  void _wakeSettleWaiter() {
    final Completer<void>? waiter = _settleWaiter;
    _settleWaiter = null;
    waiter?.complete();
  }

  /// Wakes a re-anchor waiting for the page it stepped to. With [location],
  /// a repeat of the page the step left wakes nothing.
  void _wakeRelocationWaiter([EpubLocation? location]) {
    final Completer<void>? waiter = _relocationWaiter;
    if (waiter == null) return;
    if (location != null && location.startCfi == _steppedFrom) return;
    _relocationWaiter = null;
    waiter.complete();
  }

  void handleChaptersLoaded(List<EpubChapter> chapters) {
    if (_disposed) return;
    _chapters = chapters;
    if (!_chaptersLoaded.isCompleted) _chaptersLoaded.complete();
    final ReaderProgress? last = _lastEmitted;
    if (_phase != _Phase.settled || last == null || _failed) return;
    // The title may be known now. The position is the same, and so is
    // whether it is saved.
    _send(
      ReaderProgress(
        position: last.position,
        chapterTitle: _titleFor(last.position.href),
        persist: last.persist,
      ),
    );
  }

  /// The book's locations exist, so progress is real from now on.
  void handleLocationLoaded() {
    if (_disposed || _failed) return;
    _locationsLoaded = true;
    if (_phase == _Phase.locations) _tryJump();
  }

  void handleRelocated(EpubLocation location) {
    if (_disposed || _failed) return;
    _lastLocation = location;
    _wakeRelocationWaiter(location);
    if (_isReal(location)) _reportedWithLocations = true;
    switch (_phase) {
      case _Phase.settled:
        _emit(location, persist: _chosen(location));
      case _Phase.target:
        if (_isStaleCfi(location)) {
          _fallBackToHref();
        } else if (_showsPageBeforeCfi(location)) {
          _probeFrom = location.startCfi;
          _phase = _Phase.probe;
          _navigator.next();
        } else {
          _settle(location);
        }
      case _Phase.probe:
        // A repeat of the page the probe left.
        if (location.startCfi == _probeFrom) return;
        if (location.startCfi == _plan.cfi) {
          _settle(location);
          return;
        }
        // The saved CFI is inside the first page: the layout has changed.
        _probeFrom = location.startCfi;
        _phase = _Phase.probeBack;
        _navigator.previous();
      case _Phase.probeBack:
        if (location.startCfi == _probeFrom) return;
        _settle(location);
      case _Phase.chapter:
        // A relocation from elsewhere (a late one from the page before the
        // href was shown) isn't the chapter yet.
        if (!_inTargetChapter(location)) return;
        _targetPage = _pageFor(_plan.progression, location.chapterTotalPages);
        _stepOrSettle(location);
      case _Phase.stepping:
        if (!_inTargetChapter(location)) return;
        final int? page = location.chapterPage;
        // Not the page the last step asked for (a repeat of the page before).
        if (page != null && page <= _stepFromPage) return;
        _stepOrSettle(location);
      case _Phase.locations:
        _tryJump();
      case _Phase.jump:
        if (_isReal(location)) _settle(location);
    }
  }

  /// epub.js couldn't show the target: fall back to the href, then the start.
  void handleDisplayError() {
    if (_disposed || _failed) return;
    switch (_phase) {
      case _Phase.settled:
        return;
      case _Phase.target:
        if (_plan.kind == RestoreKind.cfi) {
          _fallBackToHref();
        } else {
          _fallBackToStart();
        }
      case _Phase.probe:
      case _Phase.probeBack:
        // A page is on screen, but maybe not the saved one.
        _settle(_lastLocation, offTarget: true);
      case _Phase.chapter:
      case _Phase.stepping:
      case _Phase.locations:
      case _Phase.jump:
        _fallBackToStart();
    }
  }

  void handleLoadError(EpubLoadException error) {
    if (_disposed || _failed) return;
    _fail(ReaderLoadError(error.message, error));
  }

  void handleTouchDown(double x, double y) {
    _anchor = null;
    _held = false;
    if (_disposed) return;
    final DateTime at = _now();
    _cause = at;
    _down = (x: x, y: y, at: at, inSelection: _selecting.value);
  }

  /// A short touch that barely moved is a tap, unless text is selected (when
  /// it started or now): then it clears the selection and is not a tap. Any
  /// other touch is a swipe or a long press, and a long press or a handle drag
  /// with a selection clears nothing. A down with no up (the viewer skips the
  /// up for a link) is replaced by the next down, and emits nothing.
  void handleTouchUp(double x, double y) {
    if (_disposed) return;
    final _Touch? down = _down;
    _down = null;
    if (down == null) return;
    final bool still =
        (x - down.x).abs() <= _tapSlop && (y - down.y).abs() <= _tapSlop;
    final bool short = _now().difference(down.at) < _tapTime;
    // A swipe turns the page itself. A touch that stayed put turns nothing: a
    // tap's turn comes back through [next] or [previous].
    _cause = still ? null : _now();
    if (down.inSelection || _selecting.value) {
      if (still && short) clearSelection();
      return;
    }
    if (still && short) _taps.add(ReaderTap(x, y));
  }

  /// Text is selected, or its handles are being dragged.
  void handleSelection() {
    if (_disposed) return;
    _selecting.value = true;
  }

  void handleDeselection() {
    if (_disposed) return;
    _selecting.value = false;
  }

  /// Clears the selected text. The state drops at once, so the next tap works
  /// before the viewer reports that the selection is gone.
  void clearSelection() {
    if (_disposed) return;
    _selecting.value = false;
    try {
      _navigator.clearSelection();
    } catch (error, stack) {
      _report(error, stack, 'while clearing the selection');
    }
  }

  // The restore.

  void _begin(RestorePlan plan, {required bool open, required bool probe}) {
    _plan = plan;
    _openRun = open;
    _probeRun = probe;
    _hrefFallbackUsed = false;
    _startFallbackUsed = false;
    switch (plan.kind) {
      case RestoreKind.cfi:
      case RestoreKind.start:
        _phase = _Phase.target;
      case RestoreKind.href:
        _awaitChapter(plan.href!);
      case RestoreKind.progress:
        _phase = _Phase.locations;
    }
  }

  void _awaitChapter(String href) {
    _targetChapter = _hrefPath(href);
    _targetPage = 1;
    _stepFromPage = 0;
    _phase = _Phase.chapter;
  }

  bool _inTargetChapter(EpubLocation location) {
    final String? href = location.href;
    return href == null || _hrefPath(href) == _targetChapter;
  }

  /// The first page shown for a CFI is in another chapter than the saved
  /// href, so the CFI no longer points where it did.
  bool _isStaleCfi(EpubLocation location) {
    final String? saved = _plan.href;
    final String? shown = location.href;
    return _plan.kind == RestoreKind.cfi &&
        !_hrefFallbackUsed &&
        saved != null &&
        shown != null &&
        _hrefPath(saved) != _hrefPath(shown);
  }

  /// A restore that probes (the open's, and the open's re-anchor) of a saved
  /// CFI showed a page that doesn't start at the CFI, and the chapter has a
  /// page after it. The saved start can be the line break just before a page's
  /// first word, which `display` puts at the end of the page before, so the
  /// saved page is probably the next one.
  bool _showsPageBeforeCfi(EpubLocation location) {
    final String? cfi = _plan.cfi;
    final int? page = location.chapterPage;
    final int? pages = location.chapterTotalPages;
    return _probeRun &&
        _plan.kind == RestoreKind.cfi &&
        !_hrefFallbackUsed &&
        cfi != null &&
        location.startCfi != cfi &&
        page != null &&
        pages != null &&
        page < pages;
  }

  void _stepOrSettle(EpubLocation location) {
    final int? page = location.chapterPage;
    if (page == null || page >= _targetPage) {
      _settle(location);
      return;
    }
    // One page at a time: the next step waits for this one's relocation.
    _stepFromPage = page;
    _phase = _Phase.stepping;
    _navigator.next();
  }

  void _tryJump() {
    final double? total = _plan.totalProgression;
    if (total == null) {
      _settle(_lastLocation);
      return;
    }
    // Wait until the page on screen has been reported with the locations
    // loaded. epub.js re-sends the page once they are, and that report must
    // not be taken for the page the jump goes to.
    if (!_reportedWithLocations) return;
    _phase = _Phase.jump;
    _navigator.toProgressPercentage(total.clamp(0.0, 1.0));
  }

  /// Shows the plan's href, once, and waits for the chapter; after that, the
  /// start. The clock keeps running: it starts here only when none is, so
  /// the fallback ends by the restore's own [restoreTimeout]. Whatever it
  /// settles on is off the target (see [_held]).
  void _fallBackToHref() {
    final String? href = _plan.href;
    if (_hrefFallbackUsed || href == null) {
      _fallBackToStart();
      return;
    }
    _hrefFallbackUsed = true;
    _awaitChapter(href);
    _navigator.display(href);
    if (_restoreTimer == null) _startTimer();
  }

  /// Shows the start, once, on the open; a second time is a load error. A
  /// goTo, or the open's re-anchor, settles where the reader is instead. The
  /// clock keeps running, as for [_fallBackToHref], and whatever it settles
  /// on is off the target.
  void _fallBackToStart() {
    if (!_openRun) {
      // A goTo that failed leaves the reader on the page they were reading.
      _settle(_lastLocation, offTarget: true);
      return;
    }
    if (_startFallbackUsed) {
      _fail(const ReaderLoadError("The book's first page couldn't be shown."));
      return;
    }
    _startFallbackUsed = true;
    _plan = const RestorePlan(kind: RestoreKind.start);
    _phase = _Phase.target;
    _navigator.display(_start);
    if (_restoreTimer == null) _startTimer();
  }

  void _startTimer() {
    _cancelTimer();
    _restoreTimer = Timer(restoreTimeout, _onRestoreTimeout);
  }

  void _cancelTimer() {
    _restoreTimer?.cancel();
    _restoreTimer = null;
  }

  /// The restore, or goTo, took [restoreTimeout]. It settles at once and
  /// never tries a fallback, so the spinner is up for one clock at most. It
  /// settles on the last page reported, in the target chapter or not. With
  /// none, it settles with nothing; on the open it then shows the plan's
  /// href, or the start when the plan has none, so the reader lands on a
  /// page if one ever comes. A timeout is never a load error.
  void _onRestoreTimeout() {
    _restoreTimer = null;
    if (_disposed || _failed || _phase == _Phase.settled) return;
    final EpubLocation? here = _lastLocation;
    _settle(here, offTarget: true);
    if (here != null || !_openRun) return;
    try {
      _navigator.display(_plan.href ?? _start);
    } catch (error, stack) {
      _report(error, stack, 'while showing the book after the restore');
    }
  }

  /// Ends the restore, or goTo, on [location], or on nothing.
  ///
  /// A restore that probes holds its emits (see [_held]) when it settles
  /// [offTarget] (a timeout, a display error in the probe, or a re-anchor
  /// whose target can't be shown) or after a fallback. Its target settling,
  /// the probe's, the steps', and the jump's emit as usual.
  void _settle(EpubLocation? location, {bool offTarget = false}) {
    _cancelTimer();
    _phase = _Phase.settled;
    if (_probeRun && (offTarget || _hrefFallbackUsed || _startFallbackUsed)) {
      _held = true;
    }
    if (!_ready.isCompleted) _ready.complete();
    if (location != null) _emit(location);
    _wakeSettleWaiter();
  }

  void _fail(ReaderLoadError error) {
    _failed = true;
    _cancelTimer();
    if (!_chaptersLoaded.isCompleted) _chaptersLoaded.complete();
    _loadErrors.add(error);
    _wakeSettleWaiter();
    _wakeRelocationWaiter();
  }

  // Emitting.

  /// Whether [location], reported once settled, is a place the reader chose:
  /// their place reported again (see [_place]), or the first new page within
  /// [_turnWindow] of a cause (see [_cause]), which uses the cause up. Any
  /// other page is one the viewer moved to by itself, and a cause past its
  /// window is dropped.
  bool _chosen(EpubLocation location) {
    if (location.startCfi == _place) return true;
    final DateTime? cause = _cause;
    _cause = null;
    return cause != null && _now().difference(cause) <= _turnWindow;
  }

  /// Emits [location] when its progress is real: it was computed with the
  /// book's locations (DECISION-18), and they have finished loading. While
  /// epub.js generates locations it already has some, but its total is unset
  /// and every percentage is 0. While [_held], nothing is emitted, so the
  /// saver keeps the last place.
  ///
  /// With [persist] false the page is shown and not saved. With it true the
  /// page becomes the reader's place, even when it isn't real yet, so its
  /// re-send once the locations exist is saved.
  void _emit(EpubLocation location, {bool persist = true}) {
    if (_held) return;
    if (persist) _place = location.startCfi;
    if (!_isReal(location)) return;
    final String? href = location.href;
    _send(
      ReaderProgress(
        position: ReadingPosition.epub(
          cfi: location.startCfi,
          href: href,
          progression: chapterProgression(
            location.chapterPage,
            location.chapterTotalPages,
          ),
          totalProgression: location.progress,
        ),
        chapterTitle: _titleFor(href),
        persist: persist,
      ),
    );
  }

  bool _isReal(EpubLocation location) =>
      location.locationsReady && _locationsLoaded;

  void _send(ReaderProgress progress) {
    _lastEmitted = progress;
    if (progress.persist) _lastSaved = progress;
    _progress.add(progress);
  }

  /// The title of the first contents entry, depth first, for [href]'s file.
  /// With no match it is the last title found, so a chapter split over files
  /// keeps its title.
  String? _titleFor(String? href) {
    if (href == null) return _lastTitle;
    final String path = _hrefPath(href);
    for (final EpubChapter chapter in _depthFirst(_chapters)) {
      if (_hrefPath(chapter.href) == path) {
        return _lastTitle = chapter.title.trim();
      }
    }
    return _lastTitle;
  }

  void _report(Object error, StackTrace stack, String context) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'epub reader',
        context: ErrorDescription(context),
      ),
    );
  }
}
