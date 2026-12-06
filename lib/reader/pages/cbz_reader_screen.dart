import 'dart:async';

import 'package:arcana_ebook_reader/reader/pages/cbz_reader_adapter.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// How far a double tap zooms.
const double _doubleTapScale = 2.5;

/// The most a pinch zooms.
const double _maxScale = 4;

/// A page is zoomed once its scale is past this (fit is exactly 1).
const double _zoomedAbove = 1.001;

/// The comic renderer that [CbzReaderAdapter.buildRenderer] returns: a pager
/// of page images, each in an [InteractiveViewer].
///
/// It draws only the pages. The reader shell owns the page colour around them,
/// the cutout padding and the saves, so there is no Scaffold, no SafeArea and
/// no database call here. While the page count loads it shows nothing: the
/// shell's loading layer covers it until the restored page is on screen.
class CbzReaderScreen extends StatefulWidget {
  const CbzReaderScreen({super.key, required this.adapter});

  final CbzReaderAdapter adapter;

  @override
  State<CbzReaderScreen> createState() => _CbzReaderScreenState();
}

class _CbzReaderScreenState extends State<CbzReaderScreen> {
  PageController? _pager;
  PageControllerNavigator? _navigator;
  int _count = 0;

  // The 1-based page the pager is on, as soon as it crosses the half-way mark.
  int _current = 1;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final int? count = await widget.adapter.loadPageCount();
    if (count == null || !mounted) return;
    final int initial = widget.adapter.initialPageFor(count);
    final PageController pager = PageController(initialPage: initial - 1);
    final PageControllerNavigator navigator = PageControllerNavigator(pager);
    widget.adapter.attachNavigator(navigator);
    setState(() {
      _pager = pager;
      _navigator = navigator;
      _count = count;
      _current = initial;
    });
  }

  @override
  void dispose() {
    final PageControllerNavigator? navigator = _navigator;
    if (navigator != null) widget.adapter.detachNavigator(navigator);
    _pager?.dispose();
    super.dispose();
  }

  void _onPageChanged(int index) {
    // A turned page starts at fit, and the pager is free again.
    setState(() {
      _current = index + 1;
      _zoomed = false;
    });
  }

  // A page that stopped moving is a settled position. Taken from the end of a
  // scroll, never from onPageChanged, which fires half-way through a swipe.
  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollEndNotification &&
        notification.depth == 0 &&
        notification.metrics is PageMetrics) {
      final double? page = (notification.metrics as PageMetrics).page;
      if (page != null) widget.adapter.handleScrollSettled(page.round() + 1);
    }
    return false;
  }

  void _onZoomChanged(bool zoomed) {
    if (zoomed == _zoomed) return;
    setState(() => _zoomed = zoomed);
  }

  @override
  Widget build(BuildContext context) {
    final PageController? pager = _pager;
    if (pager == null) return const SizedBox.shrink();
    // Read live, so a change of navigation mode or rotation is picked up.
    final EdgeInsets insets = MediaQuery.systemGestureInsetsOf(context);
    final double width = MediaQuery.sizeOf(context).width;
    bool inBand(Offset position) =>
        position.dx < insets.left || position.dx >= width - insets.right;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: PageView.builder(
        controller: pager,
        // A zoomed page is panned, not turned.
        physics: _zoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        // The neighbours are built, so a swipe shows a page already decoded.
        allowImplicitScrolling: true,
        itemCount: _count,
        onPageChanged: _onPageChanged,
        itemBuilder: (BuildContext context, int index) => RawGestureDetector(
          // The guard is off while zoomed, so an edge pan of a zoomed page
          // keeps working. The detector stays in the tree either way, so the
          // page is never remounted.
          gestures: _zoomed
              ? const <Type, GestureRecognizerFactory>{}
              : <Type, GestureRecognizerFactory>{
                  _EdgeBandGuard:
                      GestureRecognizerFactoryWithHandlers<_EdgeBandGuard>(
                        _EdgeBandGuard.new,
                        (_EdgeBandGuard guard) {
                          guard
                            ..inBand = inBand
                            ..onStart = (_) {};
                        },
                      ),
                },
          behavior: HitTestBehavior.translucent,
          child: _CbzPage(
            key: ValueKey<int>(index),
            adapter: widget.adapter,
            page: index + 1,
            currentPage: _current,
            onZoomChanged: _onZoomChanged,
          ),
        ),
      ),
    );
  }
}

/// Keeps a drag that starts in a system-gesture band from turning the page.
///
/// Under immersiveSticky, Android delivers a completed side-edge system swipe
/// (Back, or revealing the bars) to the app as a drag too. It sits deeper in
/// the tree than the pager's own drag recognizer, so it sees each move first
/// and wins the arena at the same touch slop: the pager's drag is rejected, the
/// page stays put and nothing flings. It tracks a pointer only when the pointer
/// goes down in the band, and a tap never reaches its slop, so taps there are
/// unchanged. With gesture insets of 0 it tracks nothing.
class _EdgeBandGuard extends HorizontalDragGestureRecognizer {
  /// Whether a global position is in the left or right band.
  bool Function(Offset position) inBand = (Offset _) => false;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      super.isPointerAllowed(event) && inBand(event.position);
}

/// One page of the pager: the image fitted to the page area, pinch to zoom,
/// double tap to zoom to a point and back.
class _CbzPage extends StatefulWidget {
  const _CbzPage({
    super.key,
    required this.adapter,
    required this.page,
    required this.currentPage,
    required this.onZoomChanged,
  });

  final CbzReaderAdapter adapter;

  /// 1-based.
  final int page;

  /// The page the pager is on. Every other page is back at fit.
  final int currentPage;

  /// Tells the pager whether this page, when it is the current one, is zoomed.
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_CbzPage> createState() => _CbzPageState();
}

class _CbzPageState extends State<_CbzPage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transform = TransformationController();
  late final AnimationController _zoom = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );

  Offset _doubleTapAt = Offset.zero;
  bool _reported = false;

  bool get _isCurrent => widget.page == widget.currentPage;

  double get _scale => _transform.value.getMaxScaleOnAxis();

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransform);
  }

  @override
  void didUpdateWidget(_CbzPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A page the reader has turned away from goes back to fit.
    if (oldWidget.currentPage != widget.currentPage && !_isCurrent) {
      _zoom.stop();
      _transform.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _transform.removeListener(_onTransform);
    _zoom.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _onTransform() {
    if (_isCurrent) widget.onZoomChanged(_scale > _zoomedAbove);
  }

  // At fit: to [_doubleTapScale] with the tapped point in the middle of the
  // page area (kept inside the page). Zoomed: back to fit.
  void _toggleZoom(Size area) {
    final Matrix4 target;
    if (_scale > _zoomedAbove) {
      target = Matrix4.identity();
    } else {
      const double s = _doubleTapScale;
      final double tx = (area.width / 2 - s * _doubleTapAt.dx).clamp(
        -(s - 1) * area.width,
        0.0,
      );
      final double ty = (area.height / 2 - s * _doubleTapAt.dy).clamp(
        -(s - 1) * area.height,
        0.0,
      );
      target = Matrix4(s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1);
    }
    final Animation<Matrix4> animation = _zoom.drive(
      Matrix4Tween(
        begin: _transform.value,
        end: target,
      ).chain(CurveTween(curve: Curves.easeOut)),
    );
    void step() => _transform.value = animation.value;
    animation.addListener(step);
    unawaited(
      _zoom.forward(from: 0).whenComplete(() => animation.removeListener(step)),
    );
  }

  // The first frame of the page, or its failure, goes to the adapter after
  // this build, never during it.
  void _report({required bool failed}) {
    if (_reported) return;
    _reported = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (failed) {
        widget.adapter.handlePageFailed(widget.page);
      } else {
        widget.adapter.handlePageShown(widget.page);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size area = constraints.biggest;
        final double ratio = MediaQuery.devicePixelRatioOf(context);
        // Decoded at the size it is shown at, never at the file's size.
        final ImageProvider<Object> image = ResizeImage(
          widget.adapter.imageFor(widget.page),
          width: (area.width * ratio).ceil().clamp(1, 1 << 30),
          height: (area.height * ratio).ceil().clamp(1, 1 << 30),
          policy: ResizeImagePolicy.fit,
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (TapUpDetails details) =>
              widget.adapter.handleTap(details.localPosition, area),
          onDoubleTapDown: (TapDownDetails details) =>
              _doubleTapAt = details.localPosition,
          onDoubleTap: () => _toggleZoom(area),
          child: InteractiveViewer(
            transformationController: _transform,
            minScale: 1,
            maxScale: _maxScale,
            onInteractionStart: (_) => _zoom.stop(),
            child: Image(
              image: image,
              fit: BoxFit.contain,
              frameBuilder:
                  (
                    BuildContext context,
                    Widget child,
                    int? frame,
                    bool wasSynchronouslyLoaded,
                  ) {
                    if (frame == null && !wasSynchronouslyLoaded) {
                      return _PageLoading(adapter: widget.adapter);
                    }
                    _report(failed: false);
                    return child;
                  },
              errorBuilder:
                  (BuildContext context, Object error, StackTrace? stack) {
                    _report(failed: true);
                    return _PageFailed(adapter: widget.adapter);
                  },
            ),
          ),
        );
      },
    );
  }
}

/// The reader palette's colours for the placeholders around a page: the shell
/// has applied a reader theme, else the app theme's.
class _PlaceholderColors extends StatelessWidget {
  const _PlaceholderColors({required this.adapter, required this.builder});

  final CbzReaderAdapter adapter;
  final Widget Function(BuildContext context, Color text, Color muted) builder;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ReaderThemeKind?>(
      valueListenable: adapter.readerTheme,
      builder: (BuildContext context, ReaderThemeKind? kind, Widget? _) {
        final ThemeData theme = Theme.of(context);
        final ReaderPalette? palette = kind == null
            ? null
            : theme.extension<ReaderPalettes>()?.paletteFor(kind);
        return builder(
          context,
          palette?.text ?? theme.colorScheme.onSurface,
          palette?.muted ?? theme.colorScheme.onSurfaceVariant,
        );
      },
    );
  }
}

/// A page whose image is still loading: a small spinner.
class _PageLoading extends StatelessWidget {
  const _PageLoading({required this.adapter});

  final CbzReaderAdapter adapter;

  @override
  Widget build(BuildContext context) {
    return _PlaceholderColors(
      adapter: adapter,
      builder: (BuildContext context, Color text, Color muted) => Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(strokeWidth: 2, color: text),
        ),
      ),
    );
  }
}

/// A page that couldn't be read or decoded: a quiet icon and one line, never a
/// blank page.
class _PageFailed extends StatelessWidget {
  const _PageFailed({required this.adapter});

  final CbzReaderAdapter adapter;

  @override
  Widget build(BuildContext context) {
    return _PlaceholderColors(
      adapter: adapter,
      builder: (BuildContext context, Color text, Color muted) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.broken_image_outlined, size: 48, color: muted),
              const SizedBox(height: 8),
              Text(
                "This page couldn't be shown.",
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
