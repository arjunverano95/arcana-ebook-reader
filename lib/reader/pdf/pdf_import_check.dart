import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arcana_ebook_reader/formats/formats.dart'
    show ImportErrorKind, ImportException;
import 'package:pdfrx/pdfrx.dart'
    show PdfDocument, PdfImageExt, PdfPasswordException, pdfrxFlutterInitialize;

/// What the import check learned about a PDF that opened.
class PdfImportCheck {
  const PdfImportCheck({
    required this.pageCount,
    this.cover,
    this.coverMediaType,
  });

  final int pageCount;

  /// PNG of page 1, [pdfCoverWidthPx] wide; null when the render failed.
  final Uint8List? cover;

  /// `image/png` when [cover] is set, else null.
  final String? coverMediaType;
}

/// Width in px of the rendered cover: 120 dp at 3x, the widest library tile (lib/widgets/bookTile.dart:92).
const int pdfCoverWidthPx = 360;

/// The seam the tests replace. The default is backed by pdfrx.
abstract interface class PdfProbe {
  int get pageCount;

  /// Page 1 rendered [width] px wide (height from the page's aspect ratio), as PNG bytes, or null.
  Future<Uint8List?> renderFirstPagePng({required int width});

  Future<void> dispose();
}

typedef PdfProbeOpener = Future<PdfProbe> Function(File file);

/// Opens [file] with an empty password and reads its page count and a cover.
///
/// A PDF that needs a user password is refused as [ImportErrorKind.drmProtected];
/// one that opens with the empty password (owner-password-only encryption
/// included) is accepted. A failed cover render is not an error: the cover stays
/// null and the library shows its title placeholder.
Future<PdfImportCheck> checkPdfImport(File file, {PdfProbeOpener? open}) async {
  final opener = open ?? _openWithPdfrx;
  final PdfProbe probe;
  try {
    probe = await opener(file);
  } on PdfPasswordException {
    throw const ImportException(
      ImportErrorKind.drmProtected,
      'This PDF is protected: it needs a password to open.',
      detected: 'pdf',
    );
  } on ImportException {
    rethrow;
  } catch (e) {
    throw ImportException(
      ImportErrorKind.corrupt,
      'This PDF could not be opened: $e',
      detected: 'pdf',
    );
  }

  try {
    final pageCount = probe.pageCount;
    if (pageCount < 1) {
      throw const ImportException(
        ImportErrorKind.corrupt,
        'This PDF has no pages.',
        detected: 'pdf',
      );
    }

    Uint8List? cover;
    try {
      cover = await probe.renderFirstPagePng(width: pdfCoverWidthPx);
    } catch (_) {
      cover = null;
    }
    if (cover == null || cover.isEmpty) {
      return PdfImportCheck(pageCount: pageCount);
    }
    return PdfImportCheck(
      pageCount: pageCount,
      cover: cover,
      coverMediaType: 'image/png',
    );
  } finally {
    await probe.dispose();
  }
}

Future<PdfProbe> _openWithPdfrx(File file) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openFile(
    file.path,
    passwordProvider: () => null,
    firstAttemptByEmptyPassword: true,
  );
  return _PdfrxProbe(doc);
}

class _PdfrxProbe implements PdfProbe {
  _PdfrxProbe(this._doc);

  final PdfDocument _doc;

  @override
  int get pageCount => _doc.pages.length;

  @override
  Future<Uint8List?> renderFirstPagePng({required int width}) async {
    final page = _doc.pages.first;
    final w = width < 1 ? 1 : width;
    final h = page.width > 0
        ? (w * page.height / page.width).round().clamp(1, 1 << 14)
        : w;
    final pdfImage = await page.render(
      width: w,
      height: h,
      fullWidth: w.toDouble(),
      fullHeight: h.toDouble(),
      backgroundColor: 0xffffffff,
    );
    if (pdfImage == null) return null;
    try {
      final image = await pdfImage.createImage();
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        return bytes?.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        );
      } finally {
        image.dispose();
      }
    } finally {
      pdfImage.dispose();
    }
  }

  @override
  Future<void> dispose() => _doc.dispose();
}
