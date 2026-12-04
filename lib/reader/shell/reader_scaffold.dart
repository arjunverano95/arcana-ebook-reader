import 'dart:async';
import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/position_saver.dart';
import 'package:arcana_ebook_reader/reader/shell/reader_chrome.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_position_provisional.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/error_view.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Builds a control A5 puts in the reader's top bar (Contents, Bookmarks).
typedef ReaderSlotBuilder = Widget Function(
  BuildContext context,
  ReaderAdapter adapter,
  ReaderProgress? progress,
);

/// The padding that keeps a renderer clear of the display cutouts in [features]
/// on a screen of [size].
///
/// Each cutout counts toward the screen edge it is nearest to, and that side's
/// inset is how far the cutout reaches in from the edge. Other kinds of
/// feature, such as folds, are ignored. It depends only on the cutouts, never
/// on whether the system bars are showing, so it doesn't change when the
/// chrome toggles.
@visibleForTesting
EdgeInsets cutoutInsets(Size size, List<DisplayFeature> features) {
  double top = 0;
  double bottom = 0;
  double left = 0;
  double right = 0;
  for (final DisplayFeature feature in features) {
    if (feature.type != DisplayFeatureType.cutout) continue;
    final Rect rect = feature.bounds;
    final double toTop = rect.top;
    final double toBottom = size.height - rect.bottom;
    final double toLeft = rect.left;
    final double toRight = size.width - rect.right;
    final double nearest = <double>[
      toTop,
      toBottom,
      toLeft,
      toRight,
    ].reduce((double a, double b) => a < b ? a : b);
    if (nearest == toTop) {
      top = top > rect.bottom ? top : rect.bottom;
    } else if (nearest == toBottom) {
      final double depth = size.height - rect.top;
      bottom = bottom > depth ? bottom : depth;
    } else if (nearest == toLeft) {
      left = left > rect.right ? left : rect.right;
    } else {
      final double depth = size.width - rect.left;
      right = right > depth ? right : depth;
    }
  }
  return EdgeInsets.fromLTRB(
    left < 0 ? 0 : left,
    top < 0 ? 0 : top,
    right < 0 ? 0 : right,
    bottom < 0 ? 0 : bottom,
  );
}

/// The reader screen any renderer plugs into. It draws the adapter's renderer
/// full screen and immersive, turns taps into page turns and chrome toggles,
/// shows the chapter and percentage in the chrome, saves the position (debounced,
/// and at once on leave and on pause), and shows a loading layer and an error
/// view.
///
/// **It owns the adapter's lifecycle:** it calls [ReaderAdapter.dispose] in its
/// own dispose, so the caller must not dispose the adapter, and must not hand
/// the same adapter to a second scaffold. The adapter is read once, so it
/// can't be swapped on a live scaffold.
///
/// It reads no library data: [savePosition] and [onRemove] are the only ways it
/// touches the book's record.
class ReaderScaffold extends StatefulWidget {
  const ReaderScaffold({
    super.key,
    required this.title,
    required this.adapter,
    required this.savePosition,
    required this.onRemove,
    this.contentsSlot,
    this.bookmarkSlot,
    this.onClosed,
    this.saveDebounce = const Duration(milliseconds: 600),
    this.saveMaxWait = const Duration(seconds: 1),
  });

  final String title;
  final ReaderAdapter adapter;

  /// Saves a settled position. Called debounced while reading, and at once on
  /// leave and on pause.
  final Future<void> Function(ReadingPosition) savePosition;

  /// Removes the book from the library, from the error view's confirmed
  /// "Remove from library".
  final Future<void> Function() onRemove;

  /// The Contents control for the top bar. Null hides it.
  final ReaderSlotBuilder? contentsSlot;

  /// The bookmark control for the top bar. Null hides it.
  final ReaderSlotBuilder? bookmarkSlot;

  /// Called once, from dispose, with a future that completes when the last
  /// position save has finished (the pending position is flushed first). The
  /// caller uses it to refresh the library after the final save.
  final ValueChanged<Future<void>>? onClosed;

  final Duration saveDebounce;
  final Duration saveMaxWait;

  @override
  State<ReaderScaffold> createState() => _ReaderScaffoldState();
}

class _ReaderScaffoldState extends State<ReaderScaffold> {
  late final PositionSaver _saver;
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<ReaderProgress>? _progressSub;
  StreamSubscription<ReaderTap>? _tapSub;
  StreamSubscription<ReaderLoadError>? _errorSub;

  ReaderProgress? _progress;
  bool _chromeVisible = false;
  bool _ready = false;
  bool _failed = false;
  Brightness? _brightness;
  late ReadingSettings _settings;

  @override
  void initState() {
    super.initState();
    _saver = PositionSaver(
      save: widget.savePosition,
      debounce: widget.saveDebounce,
      maxWait: widget.saveMaxWait,
    );
    _lifecycle = AppLifecycleListener(onPause: () => unawaited(_saver.flush()));
    _setSystemUi(SystemUiMode.immersiveSticky);
    _progressSub = widget.adapter.progress.listen(_onProgress);
    _tapSub = widget.adapter.taps.listen(_onTap);
    _errorSub = widget.adapter.loadErrors.listen(_onLoadError);
    widget.adapter.ready.then(
      (_) {
        if (mounted) setState(() => _ready = true);
      },
      // A failed open arrives on loadErrors, which shows the error view.
      onError: (Object _) {},
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Brightness brightness = Theme.brightnessOf(context);
    if (brightness == _brightness) return;
    _brightness = brightness;
    _settings = ReadingSettings.forBrightness(brightness);
    unawaited(_applySettings(_settings));
  }

  Future<void> _applySettings(ReadingSettings settings) async {
    try {
      await widget.adapter.applySettings(settings);
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'reader shell',
          context: ErrorDescription('while applying the reading settings'),
        ),
      );
    }
  }

  void _setSystemUi(SystemUiMode mode) {
    unawaited(SystemChrome.setEnabledSystemUIMode(mode));
  }

  void _setChromeVisible(bool visible) {
    if (_chromeVisible == visible) return;
    setState(() => _chromeVisible = visible);
    // The bars return over the content, so the view keeps its size.
    _setSystemUi(
      visible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
    );
  }

  void _onTap(ReaderTap tap) {
    if (_failed) return;
    if (tap.x < 1 / 3) {
      unawaited(widget.adapter.previous());
      _setChromeVisible(false);
    } else if (tap.x > 2 / 3) {
      unawaited(widget.adapter.next());
      _setChromeVisible(false);
    } else {
      _setChromeVisible(!_chromeVisible);
    }
  }

  void _onProgress(ReaderProgress progress) {
    final ReaderProgress? previous = _progress;
    // A new place means a page turn that didn't come from a tap (a swipe).
    final bool moved =
        previous != null && !previous.position.samePlace(progress.position);
    _saver.report(progress.position);
    setState(() => _progress = progress);
    if (moved) _setChromeVisible(false);
  }

  void _onLoadError(ReaderLoadError error) {
    if (_failed) return;
    setState(() => _failed = true);
    _setSystemUi(SystemUiMode.edgeToEdge);
  }

  @override
  void dispose() {
    final Future<void> done = _saver.flush().then((_) => _saver.idle);
    final ValueChanged<Future<void>>? onClosed = widget.onClosed;
    if (onClosed == null) {
      unawaited(done);
    } else {
      onClosed(done);
    }
    _saver.dispose();
    _progressSub?.cancel();
    _tapSub?.cancel();
    _errorSub?.cancel();
    widget.adapter.dispose();
    _lifecycle.dispose();
    _setSystemUi(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = theme.extension<ReaderPalettes>()!.paletteFor(
      _settings.theme,
    );

    final Widget body;
    if (_failed) {
      body = ErrorView(
        title: widget.title,
        message: "This book couldn't be opened.",
        onBack: () => Navigator.maybePop(context),
        onRemove: widget.onRemove,
      );
    } else {
      body = Scaffold(
        backgroundColor: palette.page,
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // The renderer is padded by the cutouts only. viewPadding shrinks
            // when the system bars hide, which would resize the WebView on
            // every chrome toggle.
            Padding(
              padding: cutoutInsets(
                MediaQuery.sizeOf(context),
                MediaQuery.displayFeaturesOf(context),
              ),
              child: widget.adapter.buildRenderer(context),
            ),
            if (!_ready) _LoadingLayer(title: widget.title, palette: palette),
            ReaderChrome(
              visible: _chromeVisible,
              title: widget.title,
              progress: _progress,
              extraActions: widget.adapter.extraActions,
              contentsBuilder: _slot(widget.contentsSlot),
              bookmarkBuilder: _slot(widget.bookmarkSlot),
            ),
          ],
        ),
      );
    }

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (didPop) unawaited(_saver.flush());
      },
      child: body,
    );
  }

  WidgetBuilder? _slot(ReaderSlotBuilder? slot) {
    if (slot == null) return null;
    return (BuildContext context) => slot(context, widget.adapter, _progress);
  }
}

/// The opaque layer over the renderer until the first page is on screen. It
/// uses the reader palette's page colour, so there's no white flash.
class _LoadingLayer extends StatelessWidget {
  const _LoadingLayer({required this.title, required this.palette});

  final String title;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    final Spacing space = context.space;
    return ColoredBox(
      color: palette.page,
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(space.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: palette.text),
              ),
              SizedBox(height: space.lg),
              CircularProgressIndicator(color: palette.text),
            ],
          ),
        ),
      ),
    );
  }
}
