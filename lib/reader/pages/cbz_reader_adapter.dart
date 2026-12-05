import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/formats/cbz_pages.dart';
import 'package:arcana_ebook_reader/reader/pages/cbz_page_image.dart';
import 'package:arcana_ebook_reader/reader/pages/cbz_reader_screen.dart';
import 'package:arcana_ebook_reader/reader/pdf/pdf_reader_adapter.dart'
    show pdfPosition, restorePage;
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart' show ReaderThemeKind;
import 'package:material_ui/material_ui.dart';

export 'package:arcana_ebook_reader/reader/pages/cbz_page_image.dart'
    show CbzPageReadFn;

/// The number of pages in a comic archive. The default, `cbzPageCount`, counts
/// them on another isolate.
typedef CbzPageCountFn = Future<int> Function(File file);

/// Turns the comic's pager. The adapter drives the pager only through this, so
/// its tests run without one.
abstract class CbzNavigator {
  /// Shows [page] (1-based).
  Future<void> goToPage(int page);
}

/// The [CbzNavigator] over the pager's [PageController]. A page next to the
/// current one slides in; any other page is shown at once.
class PageControllerNavigator implements CbzNavigator {
  const PageControllerNavigator(this._controller);

  static const Duration turnDuration = Duration(milliseconds: 250);

  final PageController _controller;

  @override
  Future<void> goToPage(int page) async {
    if (!_controller.hasClients) return;
    final int current = (_controller.page ?? _controller.initialPage).round();
    final int target = page - 1;
    if ((target - current).abs() == 1) {
      await _controller.animateToPage(
        target,
        duration: turnDuration,
        curve: Curves.easeOut,
      );
    } else {
      _controller.jumpToPage(target);
    }
  }
}

/// The [ReaderAdapter] for CBZ comics: a pager of page images.
///
/// A position is the page and the page count ([pdfPosition], so the PDF and
/// comic readers share one rule), and a comic has no contents. The page
/// bytes are read off the UI isolate by [pageCount] and [readPage], which the
/// tests replace.
///
/// The renderer calls the public `handle*` methods for the pager's events; the
/// tests call them directly.
class CbzReaderAdapter implements ReaderAdapter {
  CbzReaderAdapter({
    required this.file,
    this._initial,
    CbzPageCountFn? pageCount,
    CbzPageReadFn? readPage,
    CbzNavigator? navigator,
  }) : _countPages = pageCount ?? cbzPageCount,
       _readPage = readPage ?? readCbzPage,
       _navigator = navigator,
       _navigatorInjected = navigator != null;

  /// The book file.
  final File file;

  final ReadingPosition? _initial;
  final CbzPageCountFn _countPages;
  final CbzPageReadFn _readPage;
  final bool _navigatorInjected;
  CbzNavigator? _navigator;

  /// The reader theme the shell last applied, for the placeholder around a
  /// page that can't be shown. The pages themselves are never themed.
  final ValueNotifier<ReaderThemeKind?> readerTheme =
      ValueNotifier<ReaderThemeKind?>(null);

  final StreamController<ReaderProgress> _progress =
      StreamController<ReaderProgress>.broadcast();
  final StreamController<ReaderLoadError> _loadErrors =
      StreamController<ReaderLoadError>.broadcast();
  final StreamController<ReaderTap> _taps =
      StreamController<ReaderTap>.broadcast();
  final Completer<void> _ready = Completer<void>();

  Future<int?>? _loading;
  int? _pageCount;
  int? _restoreTarget;
  int? _lastPage;
  int _jumps = 0;
  bool _failed = false;
  bool _disposed = false;

  bool get _usable => !_disposed && !_failed;

  bool get _onScreen => _usable && _ready.isCompleted;

  @override
  Widget buildRenderer(BuildContext context) => CbzReaderScreen(adapter: this);

  @override
  Stream<ReaderProgress> get progress => _progress.stream;

  @override
  Stream<ReaderLoadError> get loadErrors => _loadErrors.stream;

  @override
  Stream<ReaderTap> get taps => _taps.stream;

  @override
  Future<void> get ready => _ready.future;

  /// Only the theme: it covers the chrome and the area around the pages, not
  /// the pages themselves.
  @override
  ReaderCapabilities get capabilities => const ReaderCapabilities(
    controls: <ReaderControl>{ReaderControl.theme},
    themeCoversPage: false,
  );

  @override
  List<ReaderAction> get extraActions => const <ReaderAction>[];

  /// The page the pager opens at, once it knows the page count.
  int initialPageFor(int pageCount) => restorePage(_initial, pageCount);

  /// Counts the pages, once. The first call asks [pageCount]; every later call
  /// gives the same answer. Returns null when the count failed (the failure is
  /// on [loadErrors]) or the adapter was disposed first.
  Future<int?> loadPageCount() => _loading ??= _loadPageCount();

  /// The image of 1-based [page]. The renderer wraps it in a `ResizeImage`.
  CbzPageImage imageFor(int page) =>
      CbzPageImage(file: file, index: page - 1, read: _readPage);

  @override
  Future<void> goTo(ReadingPosition position) async {
    if (!_onScreen) return;
    final int? page = position.page;
    if (position.kind != ReadingPositionKind.page || page == null) return;
    await _jump(pdfPosition(page, _pageCount!).page!);
  }

  @override
  Future<void> next() async {
    final int? page = _lastPage;
    if (!_onScreen || page == null || page >= _pageCount!) return;
    await _jump(page + 1);
  }

  @override
  Future<void> previous() async {
    final int? page = _lastPage;
    if (!_onScreen || page == null || page <= 1) return;
    await _jump(page - 1);
  }

  /// A comic has no table of contents.
  @override
  Future<List<ContentsEntry>> contents() async => const <ContentsEntry>[];

  /// Keeps the reader theme for the placeholder and changes nothing on the
  /// pages: the shell paints the theme around them, and a comic page is never
  /// tinted.
  @override
  Future<void> applySettings(ReadingSettings settings) async {
    if (_disposed) return;
    readerTheme.value = settings.theme;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _navigator = null;
    readerTheme.dispose();
    _progress.close();
    _loadErrors.close();
    _taps.close();
  }

  // The renderer's events.

  /// The renderer has a pager to drive. Ignored when the constructor was given
  /// a navigator.
  void attachNavigator(CbzNavigator navigator) {
    if (_disposed || _navigatorInjected) return;
    _navigator = navigator;
  }

  /// The pager is gone. Ignored for a navigator that is not the current one.
  void detachNavigator(CbzNavigator navigator) {
    if (_navigatorInjected || !identical(_navigator, navigator)) return;
    _navigator = null;
  }

  /// The image of [page] (1-based) is on screen. The restored page's is the
  /// book's first frame.
  void handlePageShown(int page) => _restoredPageDone(page);

  /// The image of [page] (1-based) could not be read or decoded. The renderer
  /// shows a placeholder, and that is a page on screen: it must not hold the
  /// book closed.
  void handlePageFailed(int page) => _restoredPageDone(page);

  /// The pager stopped on [page] (1-based). Ignored before the restored page
  /// is on screen, during a jump, and for a page already emitted.
  void handleScrollSettled(int page) {
    if (!_onScreen || _jumps > 0) return;
    _emit(page);
  }

  /// The count or the archive could not be read. [cause] is for the log.
  void handleLoadFailed([Object? cause]) {
    if (!_usable) return;
    _failed = true;
    _loadErrors.add(ReaderLoadError('The comic could not be opened.', cause));
  }

  /// A single tap at [local] in a page area of [area]. It is emitted in 0..1
  /// coordinates. A double tap is the renderer's (it zooms) and never gets here.
  void handleTap(Offset local, Size area) {
    if (_disposed || area.width <= 0 || area.height <= 0) return;
    _taps.add(
      ReaderTap(
        (local.dx / area.width).clamp(0.0, 1.0),
        (local.dy / area.height).clamp(0.0, 1.0),
      ),
    );
  }

  // Helpers.

  Future<int?> _loadPageCount() async {
    if (_disposed) return null;
    final int count;
    try {
      count = await _countPages(file);
      if (count < 1) throw StateError('The comic has no pages.');
    } catch (error) {
      handleLoadFailed(error);
      return null;
    }
    if (!_usable) return null;
    _pageCount = count;
    _restoreTarget = initialPageFor(count);
    return count;
  }

  void _restoredPageDone(int page) {
    if (!_usable || _ready.isCompleted || page != _restoreTarget) return;
    _ready.complete();
    _emit(page);
  }

  /// Shows [page] and emits it, unless it is the page already emitted. The
  /// pager's own scroll-end report during the jump is dropped.
  Future<void> _jump(int page) async {
    final CbzNavigator? navigator = _navigator;
    if (navigator == null) return;
    _jumps++;
    try {
      await navigator.goToPage(page);
    } catch (error, stack) {
      _report(error, stack, 'while going to a page');
      return;
    } finally {
      _jumps--;
    }
    if (_onScreen) _emit(page);
  }

  void _emit(int page) {
    final int count = _pageCount!;
    final ReadingPosition position = pdfPosition(page, count);
    if (position.page == _lastPage) return;
    _lastPage = position.page;
    _progress.add(ReaderProgress(position: position));
  }

  void _report(Object error, StackTrace stack, String context) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'comic reader',
        context: ErrorDescription(context),
      ),
    );
  }
}
