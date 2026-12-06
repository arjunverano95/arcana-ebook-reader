import 'dart:async';
import 'dart:math' as math;

import 'package:arcana_ebook_reader/reader/epub/epub_reader_adapter.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:material_ui/material_ui.dart';

/// The system back-gesture band inside the reader's own box: the window's
/// left and right gesture insets, less however far the box already sits in
/// from that edge. 0 under 3-button navigation.
({double left, double right}) edgeSwipeBand({
  required EdgeInsets gestureInsets,
  required Rect box,
  required double windowWidth,
}) => (
  left: math.max(0, gestureInsets.left - box.left),
  right: math.max(0, gestureInsets.right - (windowWidth - box.right)),
);

/// The EPUB renderer that [EpubReaderAdapter.buildRenderer] returns: the
/// viewer, configured from the adapter, with every viewer callback wired to
/// the adapter.
///
/// It draws only the book. The reader shell owns the page, the cutout padding
/// and the saves, so there is no Scaffold, no SafeArea and no database call
/// here.
class EpubReaderScreen extends StatefulWidget {
  const EpubReaderScreen({
    super.key,
    required this.adapter,
    required this.theme,
  });

  final EpubReaderAdapter adapter;

  /// The page and text colours. The viewer reads them when the book loads;
  /// after that the adapter sends theme changes through the controller.
  final EpubTheme theme;

  @override
  State<EpubReaderScreen> createState() => _EpubReaderScreenState();
}

class _EpubReaderScreenState extends State<EpubReaderScreen> {
  // Made once, so a rebuild never hands the viewer a new source.
  late final EpubSource _source = EpubSource.fromFile(widget.adapter.file);

  bool _loaded = false;
  ({double left, double right})? _sentBand;

  @override
  void initState() {
    super.initState();
    widget.adapter.handleRendererMounted();
  }

  /// Sends the band to the page when the book is loaded and the band has
  /// changed. A failed call is dropped; the page then keeps the old band.
  void _pushBand() {
    if (!mounted || !_loaded) return;
    final RenderObject? renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final Rect box =
        renderObject.localToGlobal(Offset.zero) & renderObject.size;
    final ({double left, double right}) band = edgeSwipeBand(
      gestureInsets: MediaQuery.systemGestureInsetsOf(context),
      box: box,
      windowWidth: MediaQuery.sizeOf(context).width,
    );
    if (band == _sentBand) return;
    _sentBand = band;
    unawaited(
      widget.adapter.controller
          .setEdgeSwipeInsets(left: band.left, right: band.right)
          .catchError((Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final EpubReaderAdapter adapter = widget.adapter;
    // Read here so a change in the insets or the window rebuilds this State.
    MediaQuery.systemGestureInsetsOf(context);
    MediaQuery.sizeOf(context);
    if (_loaded) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pushBand());
    }
    final Widget viewer = EpubViewer(
      epubSource: _source,
      epubController: adapter.controller,
      initialCfi: adapter.initialTarget,
      displaySettings: EpubDisplaySettings(
        flow: EpubFlow.paginated,
        snap: true,
        theme: widget.theme,
      ),
      onRelocated: adapter.handleRelocated,
      onChaptersLoaded: adapter.handleChaptersLoaded,
      onEpubLoaded: () {
        adapter.handleEpubLoaded();
        _loaded = true;
        _pushBand();
      },
      onLocationLoaded: adapter.handleLocationLoaded,
      onLoadError: adapter.handleLoadError,
      onDisplayError: adapter.handleDisplayError,
      onTouchDown: adapter.handleTouchDown,
      onTouchUp: adapter.handleTouchUp,
      onSelection: (_, _, _, _) => adapter.handleSelection(),
      onSelectionChanging: adapter.handleSelection,
      onDeselection: adapter.handleDeselection,
    );
    return EpubSelectionBackGuard(
      selected: adapter.selecting,
      onClear: adapter.clearSelection,
      child: viewer,
    );
  }
}

/// Makes the first Back clear a text selection, so the next Back leaves. While
/// [selected] is true the pop is refused and [onClear] runs; the shell's own
/// `PopScope` then pops and flushes the position on the Back after that.
///
/// The viewer is passed through the builder's `child`, so a selection change
/// never rebuilds it.
class EpubSelectionBackGuard extends StatelessWidget {
  const EpubSelectionBackGuard({
    super.key,
    required this.selected,
    required this.onClear,
    required this.child,
  });

  final ValueListenable<bool> selected;
  final VoidCallback onClear;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: selected,
      child: child,
      builder: (BuildContext context, bool isSelected, Widget? child) {
        return PopScope(
          canPop: !isSelected,
          onPopInvokedWithResult: (bool didPop, Object? result) {
            if (!didPop && selected.value) onClear();
          },
          child: child!,
        );
      },
    );
  }
}
