import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/formats/readable_file.dart';
import 'package:arcana_ebook_reader/import/library_dirs.dart';
import 'package:arcana_ebook_reader/reader/epub/epub_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/reader/text/text_encoding_action.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The readable EPUB path for [source], converting it when it has none yet.
/// The seam over `ensureConverted`.
typedef EnsureConvertedFn = Future<String> Function(
  File source, {
  required String? contentHash,
  required int? converterVersion,
  required Directory outDir,
});

/// Converts [source] again with the codec labelled [encoding], overwriting
/// its converted file, and returns that file's path.
typedef ReconvertFn = Future<String> Function(
  File source, {
  required Directory outDir,
  required String encoding,
});

/// The reader for one converted EPUB file.
typedef EpubAdapterFactory = ReaderAdapter Function(
  File epub,
  ReadingPosition? initial,
);

/// Asks the reader for a text encoding; null means "none".
typedef PickEncodingFn = Future<String?> Function(BuildContext context);

Future<String> _defaultReconvert(
  File source, {
  required Directory outDir,
  required String encoding,
}) async {
  final ImportResult result = await prepareImport(
    source,
    outDir: outDir,
    encoding: encoding,
  );
  return result.readablePath;
}

ReaderAdapter _epubAdapter(File epub, ReadingPosition? initial) =>
    EpubReaderAdapter(file: epub, initial: initial);

/// The [ReaderAdapter] for a book the app converts to EPUB (TXT, MOBI, AZW3,
/// PalmDOC and FB2).
///
/// It resolves the converted file the first time the renderer mounts, then
/// hands every member to an [EpubReaderAdapter] over that file, so the
/// position and `totalProgression` are the EPUB reader's. It adds one action,
/// "Text encoding", for TXT and PalmDOC books: converting again with the
/// reader's codec and reopening at the same percentage.
class ConvertedReaderAdapter implements ReaderAdapter {
  ConvertedReaderAdapter({
    required this.source,
    required this.format,
    required this.contentHash,
    required this.converterVersion,
    this._initial,
    Future<Directory> Function()? convertedDir,
    EnsureConvertedFn? ensure,
    ReconvertFn? reconvert,
    EpubAdapterFactory? epubAdapter,
    PickEncodingFn? pickEncoding,
  }) : _convertedDir = convertedDir ?? convertedDirectory,
       _ensure = ensure ?? ensureConverted,
       _reconvert = reconvert ?? _defaultReconvert,
       _epubFactory = epubAdapter ?? _epubAdapter,
       _pickEncoding = pickEncoding ?? showTextEncodingPicker;

  /// The formats this adapter opens.
  static const Set<BookFormat> formats = <BookFormat>{
    BookFormat.txt,
    BookFormat.kf8,
    BookFormat.mobi7,
    BookFormat.palmDoc,
    BookFormat.fb2,
    BookFormat.fb2Zip,
  };

  /// The copy of the source file the app keeps (`Book.filePath`).
  final File source;

  final BookFormat format;
  final String? contentHash;
  final int? converterVersion;

  /// The position the book opens at.
  ReadingPosition? get initial => _initial;

  final ReadingPosition? _initial;
  final Future<Directory> Function() _convertedDir;
  final EnsureConvertedFn _ensure;
  final ReconvertFn _reconvert;
  final EpubAdapterFactory _epubFactory;
  final PickEncodingFn _pickEncoding;

  /// The renderer's covering layer, while the book is converted again.
  static const Key coveringKey = Key('converted-reader-covering');

  final StreamController<ReaderProgress> _progress =
      StreamController<ReaderProgress>.broadcast();
  final StreamController<ReaderLoadError> _loadErrors =
      StreamController<ReaderLoadError>.broadcast();
  final StreamController<ReaderTap> _taps =
      StreamController<ReaderTap>.broadcast();
  final Completer<void> _ready = Completer<void>();

  // Completes when resolution has succeeded or failed, or on dispose, so
  // contents() never hangs.
  final Completer<void> _settled = Completer<void>();

  // Bumped to rebuild the renderer.
  final ValueNotifier<int> _changes = ValueNotifier<int>(0);

  final List<StreamSubscription<Object?>> _subscriptions =
      <StreamSubscription<Object?>>[];

  ReaderAdapter? _inner;
  Directory? _dir;
  ReadingSettings? _settings;
  double? _lastTotal;
  BuildContext? _rendererContext;
  int _innerKey = 0;
  bool _resolving = false;
  bool _failed = false;
  bool _covering = false;
  bool _busy = false;
  bool _disposed = false;

  /// Whether the reader can pick the book's text encoding.
  bool get offersTextEncoding =>
      format == BookFormat.txt || format == BookFormat.palmDoc;

  @override
  Widget buildRenderer(BuildContext context) =>
      _ConvertedRenderer(adapter: this);

  @override
  Stream<ReaderProgress> get progress => _progress.stream;

  @override
  Stream<ReaderLoadError> get loadErrors => _loadErrors.stream;

  @override
  Stream<ReaderTap> get taps => _taps.stream;

  /// Completes with the first page of the EPUB on screen, never with the
  /// conversion alone.
  @override
  Future<void> get ready => _ready.future;

  @override
  ReaderCapabilities get capabilities =>
      _inner?.capabilities ??
      ReaderCapabilities(
        controls: ReaderControl.values.toSet(),
        themeCoversPage: true,
      );

  @override
  List<ReaderAction> get extraActions => offersTextEncoding
      ? <ReaderAction>[
          ReaderAction(
            label: 'Text encoding',
            icon: Icons.translate,
            onSelected: () => unawaited(changeEncoding()),
          ),
        ]
      : const <ReaderAction>[];

  @override
  Future<void> goTo(ReadingPosition position) async {
    await _inner?.goTo(position);
  }

  @override
  Future<void> next() async {
    await _inner?.next();
  }

  @override
  Future<void> previous() async {
    await _inner?.previous();
  }

  @override
  Future<List<ContentsEntry>> contents() async {
    await _settled.future;
    final ReaderAdapter? inner = _inner;
    if (_disposed || _failed || inner == null) return const <ContentsEntry>[];
    try {
      return await inner.contents();
    } catch (error, stack) {
      _report(error, stack, 'while reading the contents');
      return const <ContentsEntry>[];
    }
  }

  @override
  Future<void> applySettings(ReadingSettings settings) async {
    _settings = settings;
    await _inner?.applySettings(settings);
  }

  /// Asks for a text encoding, converts the book again with it and reopens
  /// the book at the same percentage. Does nothing once disposed, while a
  /// change is running, before the book is open, or with no renderer on
  /// screen.
  Future<void> changeEncoding() async {
    if (_disposed || _busy || _inner == null) return;
    final BuildContext? context = _rendererContext;
    final Directory? dir = _dir;
    if (context == null || !context.mounted || dir == null) return;
    _busy = true;
    try {
      final String? label = await _pickEncoding(context);
      if (label == null || _disposed) return;
      _setCovering(true);
      try {
        final String path = await _reconvert(
          source,
          outDir: dir,
          encoding: label,
        );
        if (_disposed) return;
        _swapTo(path);
      } catch (error, stack) {
        if (_disposed) return;
        _setCovering(false);
        _report(error, stack, 'while changing the text encoding');
        final BuildContext? current = _rendererContext;
        if (current != null && current.mounted) {
          ScaffoldMessenger.maybeOf(current)?.showSnackBar(
            const SnackBar(content: Text("Couldn't change the text encoding.")),
          );
        }
      }
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _rendererContext = null;
    _unsubscribe();
    _inner?.dispose();
    _inner = null;
    if (!_settled.isCompleted) _settled.complete();
    _progress.close();
    _loadErrors.close();
    _taps.close();
    _changes.dispose();
  }

  // The renderer.

  /// The renderer is on screen with [context]. The first mount starts
  /// resolving the converted file.
  void _handleRendererMounted(BuildContext context) {
    if (_disposed) return;
    _rendererContext = context;
    if (_resolving) return;
    _resolving = true;
    unawaited(_resolve());
  }

  void _handleRendererUnmounted(BuildContext context) {
    if (identical(_rendererContext, context)) _rendererContext = null;
  }

  Widget _buildContent(BuildContext context) {
    final ReaderAdapter? inner = _inner;
    if (inner == null) return const SizedBox.expand();
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        KeyedSubtree(
          key: ValueKey<int>(_innerKey),
          child: inner.buildRenderer(context),
        ),
        if (_covering) _buildCovering(context),
      ],
    );
  }

  // The page colour with a spinner, over a renderer that is not ready. The
  // reader theme is the settings' one, else the app brightness's.
  Widget _buildCovering(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderThemeKind kind =
        _settings?.theme ??
        ReadingSettings.forBrightness(Theme.brightnessOf(context)).theme;
    final ReaderPalette? palette = theme
        .extension<ReaderPalettes>()
        ?.paletteFor(kind);
    return ColoredBox(
      key: coveringKey,
      color: palette?.page ?? theme.colorScheme.surface,
      child: Center(
        child: CircularProgressIndicator(
          color: palette?.text ?? theme.colorScheme.onSurface,
        ),
      ),
    );
  }

  // Resolution and swapping.

  Future<void> _resolve() async {
    try {
      final Directory dir = await _convertedDir();
      final String path = await _ensure(
        source,
        contentHash: contentHash,
        converterVersion: converterVersion,
        outDir: dir,
      );
      if (_disposed) return;
      _dir = dir;
      final ReaderAdapter inner = _epubFactory(File(path), _initial);
      _install(inner);
      _settled.complete();
      _notify();
    } catch (error, stack) {
      if (_disposed) return;
      _failed = true;
      _report(error, stack, 'while opening the converted book');
      _loadErrors.add(
        ReaderLoadError('The book could not be converted.', error),
      );
      if (!_settled.isCompleted) _settled.complete();
    }
  }

  /// Makes [next] the current inner adapter: forwards its events and applies
  /// the settings already received.
  void _install(ReaderAdapter next) {
    _inner = next;
    _subscriptions
      ..add(
        next.progress.listen((ReaderProgress event) {
          _lastTotal = event.position.totalProgression;
          _progress.add(event);
        }),
      )
      ..add(next.loadErrors.listen(_loadErrors.add))
      ..add(next.taps.listen(_taps.add));
    unawaited(
      next.ready.then((_) {
        if (_disposed || !identical(_inner, next)) return;
        if (!_ready.isCompleted) _ready.complete();
        if (_covering) _setCovering(false);
      }),
    );
    final ReadingSettings? settings = _settings;
    if (settings != null) unawaited(_replay(next, settings));
  }

  Future<void> _replay(ReaderAdapter inner, ReadingSettings settings) async {
    try {
      await inner.applySettings(settings);
    } catch (error, stack) {
      _report(error, stack, 'while applying the reading settings');
    }
  }

  /// Opens the book again from [path], at the percentage reached.
  void _swapTo(String path) {
    final double? total = _lastTotal ?? _initial?.totalProgression;
    final ReaderAdapter next = _epubFactory(
      File(path),
      total == null ? null : ReadingPosition.epub(totalProgression: total),
    );
    final ReaderAdapter? old = _inner;
    _unsubscribe();
    _innerKey++;
    _install(next);
    _notify();
    old?.dispose();
  }

  void _unsubscribe() {
    for (final StreamSubscription<Object?> subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }

  void _setCovering(bool value) {
    if (_covering == value) return;
    _covering = value;
    _notify();
  }

  void _notify() {
    if (!_disposed) _changes.value++;
  }

  void _report(Object error, StackTrace stack, String context) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'converted reader',
        context: ErrorDescription(context),
      ),
    );
  }
}

/// The renderer that [ConvertedReaderAdapter.buildRenderer] returns. It
/// registers its context with the adapter, which starts resolving the file on
/// the first mount, and rebuilds when the adapter swaps its inner reader.
class _ConvertedRenderer extends StatefulWidget {
  const _ConvertedRenderer({required this.adapter});

  final ConvertedReaderAdapter adapter;

  @override
  State<_ConvertedRenderer> createState() => _ConvertedRendererState();
}

class _ConvertedRendererState extends State<_ConvertedRenderer> {
  @override
  void initState() {
    super.initState();
    widget.adapter._handleRendererMounted(context);
  }

  @override
  void dispose() {
    widget.adapter._handleRendererUnmounted(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.adapter._changes,
      builder: (BuildContext context, Widget? child) =>
          widget.adapter._buildContent(context),
    );
  }
}
