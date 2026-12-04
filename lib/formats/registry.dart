import 'dart:io';

import 'src/cbz.dart';
import 'src/detect.dart';
import 'src/epub_reader.dart';
import 'src/epub_writer.dart';
import 'src/errors.dart';
import 'src/fb2.dart';
import 'src/file_source.dart';
import 'src/kf8.dart';
import 'src/mobi7.dart';
import 'src/model.dart';
import 'src/palmdoc.dart';
import 'src/pdf.dart';
import 'src/prepare.dart';
import 'src/text/detect_encoding.dart';
import 'src/txt.dart';

/// The format ids, the values the app stores in `Books.fileType`. The ids are
/// closed: a new one is a decision, not an edit.
abstract final class FormatIds {
  static const epub = 'epub';
  static const pdf = 'pdf';
  static const txt = 'txt';
  static const kf8 = 'kf8';
  static const mobi = 'mobi';
  static const fb2 = 'fb2';
  static const cbz = 'cbz';
}

/// The ids v1 imports. **The cut order edits this set** (master plan, "The cut
/// order"): an id removed here is refused at import with
/// [ImportErrorKind.unsupportedFormat] (E1), by [detect] and by
/// [prepareImportSync], and nothing else changes. The registry itself keeps
/// every entry.
const Set<String> v1Formats = {
  FormatIds.epub,
  FormatIds.pdf,
  FormatIds.txt,
  FormatIds.kf8,
  FormatIds.mobi,
  FormatIds.fb2,
  FormatIds.cbz,
};

/// Bump this whenever any converter's output bytes change. A converted book
/// is a file the reader opens, and a saved reading position (a CFI) points
/// into that file, so it is only stable for the same converter output. The
/// version is part of the converted file's name ([convertedPathFor]), so a
/// bumped version leaves old files alone and converts again under a new name.
const int converterVersion = 1;

/// Where the converted EPUB of the book whose source SHA-256 is [hash] lives:
/// `<booksDir>/<hash>.v<converterVersion>.epub`.
///
/// [booksDir] is named because `lib/formats` is pure Dart and cannot know the
/// app's books directory.
String convertedPathFor(String hash, int converterVersion, {required String booksDir}) {
  final sep = Platform.pathSeparator;
  final dir = booksDir.endsWith(sep) || booksDir.endsWith('/') ? booksDir : '$booksDir$sep';
  return '$dir$hash.v$converterVersion.epub';
}

/// What a [FormatHandler] works on: one detected file.
class FormatInput {
  final Detection detection;
  final FileSource source;

  /// The title of last resort, from the file name.
  final String fallbackTitle;

  /// Non-fatal problems; a handler appends to it.
  final List<String> warnings;

  /// Where a converting handler writes its EPUB. Null for a format that is
  /// read in place.
  final EpubWriter? writer;

  const FormatInput({
    required this.detection,
    required this.source,
    required this.fallbackTitle,
    required this.warnings,
    this.writer,
  });
}

/// A handler's result: the metadata with its cover, and for a converted book
/// the table of contents (empty otherwise).
typedef HandlerResult = ({BookMetadata meta, List<NavPoint> toc});

/// Reads a format's metadata and cover and, when its entry [FormatEntry.converts],
/// writes the EPUB through [FormatInput.writer]. Throws [ImportException].
typedef FormatHandler = HandlerResult Function(FormatInput input);

/// One format of the registry.
class FormatEntry {
  /// A [FormatIds] value.
  final String id;

  /// How the format is named in a message to the user.
  final String displayName;

  /// What the content detector can return for this id: its detector.
  final Set<BookFormat> formats;

  /// The reader that opens the book: for a converted book, the EPUB reader.
  final ReaderKind reader;

  /// True when the book is converted to EPUB 3 at import.
  final bool converts;

  final FormatHandler handler;

  const FormatEntry({
    required this.id,
    required this.displayName,
    required this.formats,
    required this.reader,
    required this.converts,
    required this.handler,
  });
}

/// Every format, keyed by id. See [v1Formats] for the ones that are on.
const Map<String, FormatEntry> formatRegistry = {
  FormatIds.epub: FormatEntry(
    id: FormatIds.epub,
    displayName: 'EPUB',
    formats: {BookFormat.epub},
    reader: ReaderKind.epub,
    converts: false,
    handler: _epubHandler,
  ),
  FormatIds.pdf: FormatEntry(
    id: FormatIds.pdf,
    displayName: 'PDF',
    formats: {BookFormat.pdf},
    reader: ReaderKind.pdf,
    converts: false,
    handler: _pdfHandler,
  ),
  FormatIds.txt: FormatEntry(
    id: FormatIds.txt,
    displayName: 'Plain text (TXT)',
    formats: {BookFormat.txt},
    reader: ReaderKind.epub,
    converts: true,
    handler: _txtHandler,
  ),
  FormatIds.kf8: FormatEntry(
    id: FormatIds.kf8,
    displayName: 'Kindle KF8 (AZW3)',
    formats: {BookFormat.kf8},
    reader: ReaderKind.epub,
    converts: true,
    handler: _kf8Handler,
  ),
  FormatIds.mobi: FormatEntry(
    id: FormatIds.mobi,
    displayName: 'MOBI',
    formats: {BookFormat.mobi7, BookFormat.palmDoc},
    reader: ReaderKind.epub,
    converts: true,
    handler: _mobiHandler,
  ),
  FormatIds.fb2: FormatEntry(
    id: FormatIds.fb2,
    displayName: 'FictionBook (FB2)',
    formats: {BookFormat.fb2, BookFormat.fb2Zip},
    reader: ReaderKind.epub,
    converts: true,
    handler: _fb2Handler,
  ),
  FormatIds.cbz: FormatEntry(
    id: FormatIds.cbz,
    displayName: 'Comic book (CBZ)',
    formats: {BookFormat.cbz},
    reader: ReaderKind.cbz,
    converts: false,
    handler: _cbzHandler,
  ),
};

/// The entry whose detector can return [format].
FormatEntry entryForFormat(BookFormat format) {
  for (final e in formatRegistry.values) {
    if (e.formats.contains(format)) return e;
  }
  throw StateError('no registry entry for $format');
}

/// The format id [format] is stored under.
String formatIdOf(BookFormat format) => entryForFormat(format).id;

/// Whether [id] is in [v1Formats].
bool isFormatEnabled(String id) => v1Formats.contains(id);

/// Throws E1 ([ImportErrorKind.unsupportedFormat]) when [entry] is not in
/// [v1Formats].
void ensureFormatEnabled(FormatEntry entry) {
  if (isFormatEnabled(entry.id)) return;
  throw ImportException(
    ImportErrorKind.unsupportedFormat,
    '${entry.displayName} files are not supported yet',
    detected: entry.id,
  );
}

/// Identifies [src] by content, on its own isolate, and applies the [v1Formats]
/// gate. Gives the registry id, the [BookFormat] and why the detector chose it.
/// Throws [ImportException] for an empty, unknown, unsupported,
/// DRM-protected, corrupt or v1-disabled file.
Future<({String id, BookFormat format, String why})> detect(File src) async {
  final d = await detectFormat(src);
  final entry = entryForFormat(d.format);
  ensureFormatEnabled(entry);
  return (id: entry.id, format: d.format, why: d.why);
}

// ---------------------------------------------------------------- handlers

HandlerResult _epubHandler(FormatInput i) {
  final zip = i.detection.zip!;
  verifyZip(zip);
  return (meta: inspectEpub(zip, fallbackTitle: i.fallbackTitle, warnings: i.warnings), toc: const <NavPoint>[]);
}

HandlerResult _pdfHandler(FormatInput i) =>
    (meta: inspectPdf(i.source, fallbackTitle: i.fallbackTitle, warnings: i.warnings), toc: const <NavPoint>[]);

HandlerResult _cbzHandler(FormatInput i) {
  final zip = i.detection.zip!;
  verifyZip(zip);
  return (meta: inspectCbz(zip, fallbackTitle: i.fallbackTitle, warnings: i.warnings), toc: const <NavPoint>[]);
}

HandlerResult _txtHandler(FormatInput i) => textToEpub(
      i.source.chunks(),
      encodingSample(i.source),
      i.writer!,
      fallbackTitle: i.fallbackTitle,
      warnings: i.warnings,
    );

HandlerResult _kf8Handler(FormatInput i) {
  final book = i.detection.mobi!;
  final meta = book.meta(fallbackTitle: i.fallbackTitle);
  final toc = kf8ToEpub(book, i.writer!, meta: meta);
  i.warnings.addAll(book.warnings);
  return (meta: meta, toc: toc);
}

HandlerResult _mobiHandler(FormatInput i) {
  final d = i.detection;
  switch (d.format) {
    case BookFormat.mobi7:
      final meta = d.mobi!.meta(fallbackTitle: i.fallbackTitle);
      final toc = mobi7ToEpub(d.mobi!, i.writer!, meta: meta);
      i.warnings.addAll(d.mobi!.warnings);
      return (meta: meta, toc: toc);
    case BookFormat.palmDoc:
      return palmDocToEpub(d.pdb!, i.writer!, fallbackTitle: i.fallbackTitle, warnings: i.warnings);
    default:
      throw StateError('${d.format} is not a MOBI-family format');
  }
}

HandlerResult _fb2Handler(FormatInput i) {
  final d = i.detection;
  switch (d.format) {
    case BookFormat.fb2:
      return fb2ToEpub(i.source.chunks(), i.writer!, fallbackTitle: i.fallbackTitle, warnings: i.warnings);
    case BookFormat.fb2Zip:
      return fb2ToEpub(
        d.zip!.chunks(d.entry!, maxBytes: maxFb2Bytes),
        i.writer!,
        fallbackTitle: i.fallbackTitle,
        warnings: i.warnings,
      );
    default:
      throw StateError('${d.format} is not an FB2 format');
  }
}
