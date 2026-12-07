import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/reader/pdf/pdf_reader_screen.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart'
    show PdfOutlineNode, PdfViewerController, PdfViewerGeneralTapType;

/// Moves the PDF viewer. The adapter drives the viewer only through this, so
/// its tests run without a native PDF renderer.
abstract class PdfNavigator {
  /// Shows [page] (1-based) without animating.
  Future<void> goToPage(int page);

  /// Zooms up one step around [documentPosition], in document coordinates.
  Future<void> zoomUpAt(Offset documentPosition);
}

/// The [PdfNavigator] over the viewer's [PdfViewerController].
class PdfControllerNavigator implements PdfNavigator {
  const PdfControllerNavigator(this._controller);

  final PdfViewerController _controller;

  @override
  Future<void> goToPage(int page) =>
      _controller.goToPage(pageNumber: page, duration: Duration.zero);

  @override
  Future<void> zoomUpAt(Offset documentPosition) =>
      _controller.zoomUp(loop: true, zoomCenter: documentPosition);
}

/// The position for 1-based [page] of [pageCount] pages. The page is clamped
/// to 1..[pageCount], and `totalProgression` is `page / pageCount` (page 1 of
/// 10 is 0.1, the last page is 1.0), so the footer reads "Page 3 of 10 · 30%"
/// and a finished PDF reads 100%. With no pages (`pageCount < 1`) the page is
/// at least 1 and there is no `totalProgression`.
ReadingPosition pdfPosition(int page, int pageCount) {
  if (pageCount < 1) {
    return ReadingPosition.page(
      page: page < 1 ? 1 : page,
      pageCount: pageCount,
    );
  }
  final int clamped = page.clamp(1, pageCount);
  return ReadingPosition.page(
    page: clamped,
    pageCount: pageCount,
    totalProgression: clamped / pageCount,
  );
}

/// The page the reader opens at: [saved]'s page, clamped to 1..[pageCount].
/// A missing position, an EPUB one, or one with no page opens at page 1.
int restorePage(ReadingPosition? saved, int pageCount) {
  final int? page = saved?.page;
  if (saved == null || saved.kind != ReadingPositionKind.page || page == null) {
    return 1;
  }
  return page.clamp(1, pageCount < 1 ? 1 : pageCount);
}

/// The contents entries for an outline. Each target is the entry's page. A
/// node with no destination is dropped and its children take its place.
List<ContentsEntry> contentsFromOutline(
  List<PdfOutlineNode> nodes,
  int pageCount,
) {
  final List<ContentsEntry> entries = <ContentsEntry>[];
  for (final PdfOutlineNode node in nodes) {
    final List<ContentsEntry> children = contentsFromOutline(
      node.children,
      pageCount,
    );
    final int? page = node.dest?.pageNumber;
    if (page == null) {
      entries.addAll(children);
      continue;
    }
    entries.add(
      ContentsEntry(
        title: node.title.trim(),
        target: pdfPosition(page, pageCount),
        children: children,
      ),
    );
  }
  return entries;
}

/// The [ReaderAdapter] for PDF books, over pdfrx's `PdfViewer`.
///
/// pdfrx restores the page itself ([initialPageFor] is its initial page), so
/// the adapter emits nothing until the viewer is ready, then emits the restored
/// page and each page change after it.
///
/// The renderer calls the public `handle*` methods for the viewer's
/// callbacks; the tests call them directly.
class PdfReaderAdapter implements ReaderAdapter {
  PdfReaderAdapter({
    required this.file,
    this._initial,
    PdfViewerController? controller,
    PdfNavigator? navigator,
  }) : controller = controller ?? PdfViewerController() {
    _navigator = navigator ?? PdfControllerNavigator(this.controller);
  }

  /// The book file.
  final File file;

  /// The controller the renderer hands to the viewer.
  final PdfViewerController controller;

  final ReadingPosition? _initial;
  late final PdfNavigator _navigator;

  final StreamController<ReaderProgress> _progress =
      StreamController<ReaderProgress>.broadcast();
  final StreamController<ReaderLoadError> _loadErrors =
      StreamController<ReaderLoadError>.broadcast();
  final StreamController<ReaderTap> _taps =
      StreamController<ReaderTap>.broadcast();
  final Completer<void> _ready = Completer<void>();

  // Completes when the viewer is ready, or the load failed, or on dispose, so
  // contents() never hangs.
  final Completer<void> _settled = Completer<void>();

  int? _pageCount;
  int? _lastPage;
  int _jumps = 0;
  Future<List<PdfOutlineNode>>? _outline;
  BuildContext? _rendererContext;
  bool _failed = false;
  bool _disposed = false;

  bool get _usable => !_disposed && !_failed;

  bool get _onScreen => _usable && _ready.isCompleted;

  @override
  Widget buildRenderer(BuildContext context) => PdfReaderScreen(adapter: this);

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
  List<ReaderAction> get extraActions => <ReaderAction>[
    ReaderAction(
      label: 'Go to page',
      icon: Icons.pin_outlined,
      onSelected: _askForPage,
    ),
  ];

  /// The page the viewer opens at, once it knows the page count.
  int initialPageFor(int pageCount) => restorePage(_initial, pageCount);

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

  @override
  Future<List<ContentsEntry>> contents() async {
    await _settled.future;
    final Future<List<PdfOutlineNode>>? outline = _outline;
    final int? pageCount = _pageCount;
    if (!_usable || outline == null || pageCount == null) {
      return const <ContentsEntry>[];
    }
    return contentsFromOutline(await outline, pageCount);
  }

  /// Keeps [settings] and changes nothing on the page: the theme paints the
  /// shell around the pages, and the pages stay as the PDF draws them.
  @override
  Future<void> applySettings(ReadingSettings settings) async {}

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _rendererContext = null;
    if (!_settled.isCompleted) _settled.complete();
    _progress.close();
    _loadErrors.close();
    _taps.close();
  }

  // The viewer's callbacks.

  /// The renderer is on screen. [context] is the one the Go-to-page dialog
  /// opens on.
  void handleRendererMounted(BuildContext context) {
    if (_disposed) return;
    _rendererContext = context;
  }

  /// The viewer has laid out and shown the restored page.
  void handleViewerReady(
    int pageCount,
    Future<List<PdfOutlineNode>> Function() loadOutline,
  ) {
    if (!_usable || _ready.isCompleted) return;
    _pageCount = pageCount < 1 ? 1 : pageCount;
    _outline = _load(loadOutline);
    _ready.complete();
    _settled.complete();
    _emit(restorePage(_initial, _pageCount!));
  }

  /// The viewer's current page changed. Ignored before the viewer is ready,
  /// while a jump is under way, and for a page already emitted.
  void handlePageChanged(int? page) {
    if (!_onScreen || page == null || _jumps > 0) return;
    _emit(page);
  }

  void handleLoadFailed([Object? cause]) {
    if (!_usable) return;
    _failed = true;
    if (!_settled.isCompleted) _settled.complete();
    _loadErrors.add(ReaderLoadError('The PDF could not be opened.', cause));
  }

  /// A tap in the viewer. A tap is emitted in 0..1 coordinates, a double tap
  /// zooms up around [documentPosition], and anything else is left to the
  /// viewer. Returns whether the tap was handled.
  bool handleGeneralTap(
    PdfViewerGeneralTapType type,
    Offset local,
    Size viewSize,
    Offset documentPosition,
  ) {
    if (_disposed) return false;
    switch (type) {
      case PdfViewerGeneralTapType.tap:
        if (viewSize.width > 0 && viewSize.height > 0) {
          _taps.add(
            ReaderTap(
              (local.dx / viewSize.width).clamp(0.0, 1.0),
              (local.dy / viewSize.height).clamp(0.0, 1.0),
            ),
          );
        }
        return true;
      case PdfViewerGeneralTapType.doubleTap:
        unawaited(_zoomUp(documentPosition));
        return true;
      case PdfViewerGeneralTapType.longPress:
      case PdfViewerGeneralTapType.secondaryTap:
        return false;
    }
  }

  // Helpers.

  Future<List<PdfOutlineNode>> _load(
    Future<List<PdfOutlineNode>> Function() loadOutline,
  ) async {
    try {
      return await loadOutline();
    } catch (error, stack) {
      _report(error, stack, 'while reading the PDF outline');
      return const <PdfOutlineNode>[];
    }
  }

  /// Shows [page] and emits it, unless it is the page already emitted. The
  /// viewer's own page-change report during the jump is dropped.
  Future<void> _jump(int page) async {
    _jumps++;
    try {
      await _navigator.goToPage(page);
    } catch (error, stack) {
      _report(error, stack, 'while going to a page');
      return;
    } finally {
      _jumps--;
    }
    if (_onScreen) _emit(page);
  }

  Future<void> _zoomUp(Offset documentPosition) async {
    try {
      await _navigator.zoomUpAt(documentPosition);
    } catch (error, stack) {
      _report(error, stack, 'while zooming');
    }
  }

  void _emit(int page) {
    final int count = _pageCount!;
    final ReadingPosition position = pdfPosition(page, count);
    if (position.page == _lastPage) return;
    _lastPage = position.page;
    _progress.add(ReaderProgress(position: position));
  }

  Future<void> _askForPage() async {
    final BuildContext? context = _rendererContext;
    final int? pageCount = _pageCount;
    if (!_onScreen ||
        context == null ||
        !context.mounted ||
        pageCount == null) {
      return;
    }
    final int? page = await showGoToPageDialog(
      context,
      pageCount: pageCount,
      currentPage: _lastPage ?? 1,
    );
    if (page != null) await goTo(pdfPosition(page, pageCount));
  }

  void _report(Object error, StackTrace stack, String context) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'pdf reader',
        context: ErrorDescription(context),
      ),
    );
  }
}

/// Asks for a page number from 1 to [pageCount]. Returns the page, or null
/// when the reader cancels. [currentPage] is shown as a hint.
Future<int?> showGoToPageDialog(
  BuildContext context, {
  required int pageCount,
  required int currentPage,
}) {
  return showDialog<int>(
    context: context,
    builder: (BuildContext context) =>
        _GoToPageDialog(pageCount: pageCount, currentPage: currentPage),
  );
}

class _GoToPageDialog extends StatefulWidget {
  const _GoToPageDialog({required this.pageCount, required this.currentPage});

  final int pageCount;
  final int currentPage;

  @override
  State<_GoToPageDialog> createState() => _GoToPageDialogState();
}

class _GoToPageDialogState extends State<_GoToPageDialog> {
  final TextEditingController _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final int? page = int.tryParse(_text.text.trim());
    if (page == null || page < 1 || page > widget.pageCount) {
      setState(() => _error = 'Enter a page from 1 to ${widget.pageCount}.');
      return;
    }
    Navigator.of(context).pop(page);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Go to page'),
      content: TextField(
        controller: _text,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: <TextInputFormatter>[
          FilteringTextInputFormatter.digitsOnly,
        ],
        textInputAction: TextInputAction.go,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          hintText: '1–${widget.pageCount}',
          helperText: 'On page ${widget.currentPage}',
          errorText: _error,
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Go')),
      ],
    );
  }
}
