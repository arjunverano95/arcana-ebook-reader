import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'src/cbz.dart';
import 'src/errors.dart';
import 'src/file_source.dart';
import 'src/zip_reader.dart';

/// The most one comic page may inflate to when it is read for the reader.
/// A page over this is refused with [ImportErrorKind.tooLarge], the same limit
/// a ZIP bomb meets in the importer.
const int maxCbzPageBytes = 64 << 20;

/// Runs [f] with the comic archive at [file] open, and closes it on every path.
/// A [FileSystemException] thrown mid-read is [ImportErrorKind.io], as
/// `prepareImport` reports one.
T _withZip<T>(File file, T Function(ZipReader zip) f) {
  final src = FileSource.open(file);
  try {
    return f(ZipReader.open(src));
  } on FileSystemException catch (e) {
    throw ImportException(ImportErrorKind.io, '${e.message} (${e.path})', detected: 'cbz');
  } finally {
    src.close();
  }
}

/// The number of pages in the comic archive [file]: the images the import
/// counts, with `__MACOSX` entries and dot-files left out.
///
/// Throws [ImportException]: [ImportErrorKind.io] when [file] cannot be opened
/// or read, [ImportErrorKind.corrupt] when the archive has no pages, and the
/// typed error of the ZIP reader when the archive itself is damaged.
int cbzPageCountSync(File file) => _withZip(file, (zip) {
      final pages = cbzPages(zip);
      if (pages.isEmpty) corrupt('comic archive has no pages', detected: 'cbz');
      return pages.length;
    });

/// The bytes of the page at 0-based [index] of the comic archive [file], in
/// the order the import counted them (natural order, so `p2` comes before
/// `p10`). Page 0 is the import's cover fallback. The bytes are the image as
/// stored, at most [maxCbzPageBytes] long.
///
/// Throws a [RangeError] when [index] is not a page of the archive. Throws
/// [ImportException]: [ImportErrorKind.io] when [file] cannot be opened or
/// read, [ImportErrorKind.corrupt] when the archive has no pages, and the
/// typed error of the ZIP reader when the archive or the page is damaged,
/// encrypted ([ImportErrorKind.drmProtected]), compressed in a method it does
/// not decode, or over [maxCbzPageBytes] ([ImportErrorKind.tooLarge]).
Uint8List readCbzPageSync(File file, int index) => _withZip(file, (zip) {
      final pages = cbzPages(zip);
      if (pages.isEmpty) corrupt('comic archive has no pages', detected: 'cbz');
      RangeError.checkValidIndex(index, pages, 'index');
      return zip.read(pages[index], maxBytes: maxCbzPageBytes);
    });

/// [cbzPageCountSync] on a separate isolate, so the UI isolate is not held up.
///
/// Returns the number of pages in [file]. Throws what [cbzPageCountSync]
/// throws; an [ImportException] crosses the isolate unchanged.
Future<int> cbzPageCount(File file) {
  final path = file.path;
  return Isolate.run(() => cbzPageCountSync(File(path)));
}

/// [readCbzPageSync] on a separate isolate, so the UI isolate is not held up.
///
/// Returns the bytes of the page at 0-based [index] of [file]. Throws what
/// [readCbzPageSync] throws, a [RangeError] and an [ImportException] included.
Future<Uint8List> readCbzPage(File file, int index) {
  final path = file.path;
  return Isolate.run(() => readCbzPageSync(File(path), index));
}
