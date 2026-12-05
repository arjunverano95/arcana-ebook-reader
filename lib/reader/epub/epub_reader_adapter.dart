import 'dart:async';
import 'dart:io';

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

  /// The target is on screen. Relocations are emitted.
  settled,
}

/// The [ReaderAdapter] for EPUB books, over the vendored `EpubViewer`.
///
/// It restores the saved position, and emits nothing (and doesn't complete
/// [ready]) until that position is on screen or [restoreTimeout] passes, so
/// the steps on the way never reach the shell's saver. After that it emits
/// each position the viewer reports once the book's locations exist.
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
       _openPlan = planRestore(initial) {
    _navigator = navigator ?? EpubControllerNavigator(this.controller);
    _begin(_openPlan, open: true);
  }

  /// The book file.
  final File file;

  /// The controller the renderer hands to the viewer.
  final EpubController controller;

  /// How long a restore or a [goTo] may take before the adapter settles
  /// where the reader is.
  final Duration restoreTimeout;

  static const String _start = '0';
  static const double _tapSlop = 0.03;
  static const Duration _tapTime = Duration(milliseconds: 300);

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

  ReadingSettings? _settings;
  ReaderPalettes _palettes = const ReaderPalettes();
  bool _rendererBuilt = false;
  bool _loaded = false;
  bool _themePending = false;
  bool _locationsLoaded = false;
  bool _reportedWithLocations = false;
  bool _failed = false;
  bool _disposed = false;

  // The current restore, or goTo.
  late RestorePlan _plan;
  late _Phase _phase;
  bool _openRun = true;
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
    _rendererBuilt = true;
    final ReadingSettings settings =
        _settings ?? ReadingSettings.forBrightness(Theme.brightnessOf(context));
    return EpubReaderScreen(adapter: this, theme: _themeFor(settings));
  }

  @override
  Stream<ReaderProgress> get progress => _progress.stream;

  @override
  Stream<ReaderLoadError> get loadErrors => _loadErrors.stream;

  @override
  Stream<ReaderTap> get taps => _taps.stream;

  @override
  Future<void> get ready => _ready.future;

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
    if (_disposed || _failed) return;
    final RestorePlan plan = planRestore(position);
    _begin(plan, open: false);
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
  Future<void> next() async => _navigator.next();

  @override
  Future<void> previous() async => _navigator.previous();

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

  /// Keeps [settings] for the renderer. Once the book has loaded it also
  /// sends the theme to the viewer; before that the viewer reads it when it
  /// loads the book.
  @override
  Future<void> applySettings(ReadingSettings settings) async {
    _settings = settings;
    if (_disposed) return;
    if (!_loaded) {
      // The viewer may already have read the old theme for the load under
      // way, so send this one when the book is on screen.
      if (_rendererBuilt) _themePending = true;
      return;
    }
    await _navigator.updateTheme(_themeFor(settings));
  }

  EpubTheme _themeFor(ReadingSettings settings) {
    final ReaderPalette palette = _palettes.paletteFor(settings.theme);
    return EpubTheme.custom(
      backgroundDecoration: BoxDecoration(color: palette.page),
      foregroundColor: palette.text,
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
  }

  // The viewer's callbacks.

  /// The renderer is on screen and the viewer starts loading: the restore's
  /// clock starts.
  void handleRendererMounted() {
    if (_disposed || _failed) return;
    if (_phase == _Phase.settled || _restoreTimer != null) return;
    _startTimer();
  }

  /// A section is on screen. The viewer calls it for every section.
  void handleEpubLoaded() {
    if (_disposed || _loaded) return;
    _loaded = true;
    final ReadingSettings? settings = _settings;
    if (_themePending && settings != null) {
      _themePending = false;
      unawaited(_sendTheme(settings));
    }
  }

  Future<void> _sendTheme(ReadingSettings settings) async {
    try {
      await _navigator.updateTheme(_themeFor(settings));
    } catch (error, stack) {
      _report(error, stack, 'while applying the reader theme');
    }
  }

  void handleChaptersLoaded(List<EpubChapter> chapters) {
    if (_disposed) return;
    _chapters = chapters;
    if (!_chaptersLoaded.isCompleted) _chaptersLoaded.complete();
    final ReaderProgress? last = _lastEmitted;
    if (_phase != _Phase.settled || last == null || _failed) return;
    // The title may be known now. The position is the same.
    _send(
      ReaderProgress(
        position: last.position,
        chapterTitle: _titleFor(last.position.href),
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
    if (_isReal(location)) _reportedWithLocations = true;
    switch (_phase) {
      case _Phase.settled:
        _emit(location);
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
        // A page is on screen.
        _settle(_lastLocation);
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
    if (_disposed) return;
    _down = (x: x, y: y, at: _now(), inSelection: _selecting.value);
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

  void _begin(RestorePlan plan, {required bool open}) {
    _plan = plan;
    _openRun = open;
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

  /// The open restore of a saved CFI showed a page that doesn't start at the
  /// CFI, and the chapter has a page after it. The saved start can be the line
  /// break just before a page's first word, which `display` puts at the end of
  /// the page before, so the saved page is probably the next one.
  bool _showsPageBeforeCfi(EpubLocation location) {
    final String? cfi = _plan.cfi;
    final int? page = location.chapterPage;
    final int? pages = location.chapterTotalPages;
    return _openRun &&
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

  void _fallBackToHref() {
    final String? href = _plan.href;
    if (_hrefFallbackUsed || href == null) {
      _fallBackToStart();
      return;
    }
    _hrefFallbackUsed = true;
    _awaitChapter(href);
    _navigator.display(href);
    _startTimer();
  }

  void _fallBackToStart() {
    if (!_openRun) {
      // A goTo that failed leaves the reader on the page they were reading.
      _settle(_lastLocation);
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
    _startTimer();
  }

  void _startTimer() {
    _cancelTimer();
    _restoreTimer = Timer(restoreTimeout, _onRestoreTimeout);
  }

  void _cancelTimer() {
    _restoreTimer?.cancel();
    _restoreTimer = null;
  }

  void _onRestoreTimeout() {
    _restoreTimer = null;
    if (_disposed || _failed || _phase == _Phase.settled) return;
    final EpubLocation? here = _lastLocation;
    // On the open run, a timeout in the chapter phase means nothing in the href
    // has shown, so whatever is on screen is outside it: take the start.
    final bool chapterNeverShown =
        _openRun && _phase == _Phase.chapter && !_startFallbackUsed;
    if (!chapterNeverShown && (here != null || !_openRun)) {
      _settle(here);
      return;
    }
    // Nothing usable is on screen, and the spinner stays up while the next
    // fallback is tried: the href, then the start. A timeout is never a load
    // error.
    if (!_startFallbackUsed) {
      if (_phase == _Phase.target &&
          _plan.kind == RestoreKind.cfi &&
          !_hrefFallbackUsed &&
          _plan.href != null) {
        _fallBackToHref();
      } else {
        _fallBackToStart();
      }
      return;
    }
    // The start didn't show either: settle, and show the start once more, so
    // the reader lands on a page if one ever comes.
    _settle(null);
    try {
      _navigator.display(_start);
    } catch (error, stack) {
      _report(error, stack, 'while showing the start after the restore');
    }
  }

  void _settle(EpubLocation? location) {
    _cancelTimer();
    _phase = _Phase.settled;
    if (!_ready.isCompleted) _ready.complete();
    if (location != null) _emit(location);
  }

  void _fail(ReaderLoadError error) {
    _failed = true;
    _cancelTimer();
    if (!_chaptersLoaded.isCompleted) _chaptersLoaded.complete();
    _loadErrors.add(error);
  }

  // Emitting.

  /// Emits [location] when its progress is real: it was computed with the
  /// book's locations (DECISION-18), and they have finished loading. While
  /// epub.js generates locations it already has some, but its total is unset
  /// and every percentage is 0.
  void _emit(EpubLocation location) {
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
      ),
    );
  }

  bool _isReal(EpubLocation location) =>
      location.locationsReady && _locationsLoaded;

  void _send(ReaderProgress progress) {
    _lastEmitted = progress;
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
