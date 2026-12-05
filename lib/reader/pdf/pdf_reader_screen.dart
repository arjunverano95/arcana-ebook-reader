import 'package:arcana_ebook_reader/reader/pdf/pdf_reader_adapter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart'
    show
        PdfDocument,
        PdfDocumentRef,
        PdfTextSelectionParams,
        PdfViewer,
        PdfViewerController,
        PdfViewerGeneralTapHandlerDetails,
        PdfViewerParams;

/// The PDF renderer that [PdfReaderAdapter.buildRenderer] returns: the viewer,
/// configured from the adapter, with every viewer callback wired to the
/// adapter.
///
/// It draws only the pages. The reader shell owns the page colour around them,
/// the cutout padding and the saves, so there is no Scaffold, no SafeArea and
/// no database call here.
class PdfReaderScreen extends StatefulWidget {
  const PdfReaderScreen({super.key, required this.adapter});

  final PdfReaderAdapter adapter;

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends State<PdfReaderScreen> {
  @override
  void initState() {
    super.initState();
    widget.adapter.handleRendererMounted(context);
  }

  @override
  Widget build(BuildContext context) {
    final PdfReaderAdapter adapter = widget.adapter;
    return PdfViewer.file(
      adapter.file.path,
      controller: adapter.controller,
      params: PdfViewerParams(
        // The shell's themed page colour shows around the pages.
        backgroundColor: Colors.transparent,
        // Selection is out of scope, and a handled tap would never clear it.
        textSelectionParams: const PdfTextSelectionParams(enabled: false),
        calculateInitialPageNumber: (
          PdfDocument document,
          PdfViewerController controller,
        ) => adapter.initialPageFor(document.pages.length),
        onViewerReady: (PdfDocument document, PdfViewerController controller) =>
            adapter.handleViewerReady(
              document.pages.length,
              document.loadOutline,
            ),
        onPageChanged: adapter.handlePageChanged,
        onDocumentLoadFinished: (PdfDocumentRef ref, bool succeeded) {
          if (!succeeded) adapter.handleLoadFailed();
        },
        onGeneralTap:
            (
              BuildContext context,
              PdfViewerController controller,
              PdfViewerGeneralTapHandlerDetails details,
            ) => adapter.handleGeneralTap(
              details.type,
              details.localPosition,
              controller.isReady ? controller.viewSize : Size.zero,
              details.documentPosition,
            ),
      ),
    );
  }
}
