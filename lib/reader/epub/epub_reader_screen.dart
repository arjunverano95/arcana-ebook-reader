import 'package:arcana_ebook_reader/reader/epub/epub_reader_adapter.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:material_ui/material_ui.dart';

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

  @override
  void initState() {
    super.initState();
    widget.adapter.handleRendererMounted();
  }

  @override
  Widget build(BuildContext context) {
    final EpubReaderAdapter adapter = widget.adapter;
    return EpubViewer(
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
      onEpubLoaded: adapter.handleEpubLoaded,
      onLocationLoaded: adapter.handleLocationLoaded,
      onLoadError: adapter.handleLoadError,
      onDisplayError: adapter.handleDisplayError,
      onTouchDown: adapter.handleTouchDown,
      onTouchUp: adapter.handleTouchUp,
      onSelection: (_, _, _, _) => adapter.handleSelection(),
      onSelectionChanging: adapter.handleSelection,
      onDeselection: adapter.handleDeselection,
    );
  }
}
