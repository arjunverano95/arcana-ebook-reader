import 'dart:typed_data';

/// The formats [prepareImport] accepts, named by content, not extension.
enum BookFormat {
  epub,

  pdf,

  /// MOBI 6 ("MOBI7"): old .mobi, .prc, and DRM-free .azw.
  mobi7,

  /// KF8: .azw3, or a MOBI7+KF8 combo file (the KF8 half is converted).
  kf8,

  /// PalmDOC (PDB type TEXtREAd): .pdb/.prc plain text.
  palmDoc,

  fb2,

  /// A ZIP holding one FictionBook file.
  fb2Zip,

  txt,

  cbz,
}

/// Which reader opens [ImportResult.readablePath].
enum ReaderKind { epub, pdf, cbz }

class BookMetadata {
  /// Never empty: falls back to the file name without its extension.
  final String title;
  final List<String> authors;

  /// BCP 47 tag when the source gives one we can trust, else null.
  final String? language;
  final String? publisher;
  final String? description;

  /// Cover image bytes and their media type, when the source has one. PDF
  /// gives none (pure Dart cannot render a page; the app renders page 1).
  final Uint8List? cover;
  final String? coverMediaType;

  /// CBZ and PDF: the number of pages.
  final int? pageCount;

  const BookMetadata({
    required this.title,
    this.authors = const [],
    this.language,
    this.publisher,
    this.description,
    this.cover,
    this.coverMediaType,
    this.pageCount,
  });

  BookMetadata withCover(Uint8List? bytes, String? mediaType) => BookMetadata(
        title: title,
        authors: authors,
        language: language,
        publisher: publisher,
        description: description,
        cover: bytes,
        coverMediaType: mediaType,
        pageCount: pageCount,
      );

  @override
  String toString() =>
      'BookMetadata(title: $title, authors: $authors, language: $language, cover: ${cover == null ? 'none' : '${cover!.length} bytes $coverMediaType'}'
      '${pageCount == null ? '' : ', pages: $pageCount'})';
}

class ImportResult {
  final BookFormat format;

  /// The registry id of [format] (`epub`, `pdf`, `txt`, `kf8`, `mobi`, `fb2`,
  /// `cbz`): the value the app stores in `Books.fileType`.
  final String formatId;

  /// The converter version a converted book was written with, which is part
  /// of its file name. Null for EPUB, PDF and CBZ, which are read in place.
  final int? converterVersion;

  /// Why the detector chose [format], for logs and bug reports.
  final String detectedBy;
  final BookMetadata metadata;

  /// SHA-256 (hex) of the source bytes: the L7 duplicate key.
  final String sha256;
  final int sourceBytes;

  /// The file the reader opens: the source itself for EPUB, PDF and CBZ, or
  /// a new EPUB 3 under the output directory for every converted format.
  final String readablePath;
  final ReaderKind reader;
  final bool converted;

  /// Non-fatal problems: a skipped damaged image, a guessed encoding.
  final List<String> warnings;

  const ImportResult({
    required this.format,
    required this.formatId,
    this.converterVersion,
    required this.detectedBy,
    required this.metadata,
    required this.sha256,
    required this.sourceBytes,
    required this.readablePath,
    required this.reader,
    required this.converted,
    this.warnings = const [],
  });

  @override
  String toString() => 'ImportResult(${format.name} via $detectedBy, $metadata, sha256 ${sha256.substring(0, 12)}…, '
      '${converted ? 'converted to' : 'reads'} $readablePath${warnings.isEmpty ? '' : ', warnings: $warnings'})';
}

/// One table-of-contents entry of a converted book.
class NavPoint {
  final String label;
  final String href;
  final int depth;
  const NavPoint(this.label, this.href, [this.depth = 0]);
  @override
  String toString() => '${'  ' * depth}$label -> $href';
}
