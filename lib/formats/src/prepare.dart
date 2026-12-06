import 'dart:io';
import 'dart:isolate';

import 'package:xml/xml.dart' show XmlException;

import '../registry.dart';
import 'detect.dart';
import 'epub_writer.dart';
import 'errors.dart';
import 'file_source.dart';
import 'hash.dart';
import 'model.dart';
import 'text/codecs.dart';
import 'zip_reader.dart';

/// Every entry of an EPUB or CBZ is inflated and CRC-checked at import, up
/// to this many bytes in all, so a damaged book fails now and not on page 300.
const maxVerifyBytes = 4 << 30;

/// Detects [src] by content, hashes it, reads its metadata, and converts it
/// to EPUB 3 when the app's readers cannot open it directly. Runs on a
/// background isolate. Throws [ImportException] for every failure; nothing
/// else escapes.
///
/// A format outside the v1 set (`v1Formats`) is refused as
/// [ImportErrorKind.unsupportedFormat]. Converted books are written to
/// `convertedPathFor(sha256, converterVersion, booksDir: outDir.path)`, i.e.
/// `<outDir>/<sha256>.v<converterVersion>.epub`. EPUB, PDF and CBZ are not
/// copied: [ImportResult.readablePath] is [src] itself.
///
/// [encoding] is a codec label (a `TextCodec.name` such as 'windows-1251'). It
/// skips the guess for a TXT or PalmDOC book and is ignored by every other
/// format. A label with no codec throws [ArgumentError].
Future<ImportResult> prepareImport(
  File src, {
  required Directory outDir,
  String? encoding,
}) => Isolate.run(
  () => prepareImportSync(src, outDir: outDir, encoding: encoding),
  debugName: 'arcana-import',
);

/// [prepareImport] on the calling isolate. All I/O is synchronous: call it
/// from a background isolate, never the UI isolate. [encoding] is as for
/// [prepareImport]; it is checked before any file is touched.
ImportResult prepareImportSync(
  File src, {
  required Directory outDir,
  String? encoding,
}) {
  TextCodec? codec;
  if (encoding != null) {
    codec = codecForLabel(encoding);
    if (codec == null) {
      throw ArgumentError.value(
        encoding,
        'encoding',
        'no codec for this label',
      );
    }
  }
  String? detected;
  return _typed(() => detected, () {
    final fs = FileSource.open(src);
    try {
      if (fs.length == 0) {
        throw const ImportException(
          ImportErrorKind.empty,
          'the file is empty (0 bytes)',
        );
      }
      final hash = sha256Hex(fs);
      final d = sniff(fs);
      detected = d.format.name;
      final entry = entryForFormat(d.format);
      ensureFormatEnabled(entry);
      final title = titleFromFileName(src.path);
      final warnings = <String>[];
      if (entry.converts) {
        return _convert(entry, d, fs, hash, outDir, title, warnings, codec);
      }
      final r = entry.handler(
        FormatInput(
          detection: d,
          source: fs,
          fallbackTitle: title,
          warnings: warnings,
          encoding: codec,
        ),
      );
      return ImportResult(
        format: d.format,
        detectedBy: d.why,
        metadata: r.meta,
        sha256: hash,
        sourceBytes: fs.length,
        readablePath: src.path,
        reader: entry.reader,
        converted: false,
        warnings: warnings,
      );
    } finally {
      fs.close();
    }
  });
}

ImportResult _convert(
  FormatEntry entry,
  Detection d,
  FileSource fs,
  String hash,
  Directory outDir,
  String title,
  List<String> warnings,
  TextCodec? encoding,
) {
  try {
    outDir.createSync(recursive: true);
  } on FileSystemException catch (e) {
    throw ImportException(
      ImportErrorKind.io,
      'cannot create ${outDir.path}: ${e.message}',
    );
  }
  final w = EpubWriter.create(
    convertedPathFor(hash, converterVersion, booksDir: outDir.path),
  );
  var ok = false;
  try {
    final r = entry.handler(
      FormatInput(
        detection: d,
        source: fs,
        fallbackTitle: title,
        warnings: warnings,
        writer: w,
        encoding: encoding,
      ),
    );
    final path = w.finish(meta: r.meta, identifier: hash, toc: r.toc);
    ok = true;
    return ImportResult(
      format: d.format,
      converterVersion: converterVersion,
      detectedBy: d.why,
      metadata: r.meta,
      sha256: hash,
      sourceBytes: fs.length,
      readablePath: path,
      reader: entry.reader,
      converted: true,
      warnings: warnings,
    );
  } finally {
    if (!ok) w.abort();
  }
}

/// Inflates and CRC-checks every entry, discarding the bytes.
void verifyZip(ZipReader zip) {
  var total = 0;
  for (final e in zip.entries) {
    if (e.isDirectory) continue;
    total += e.size;
    if (total > maxVerifyBytes) {
      tooLarge('archive inflates to over ${maxVerifyBytes >> 30} GB');
    }
    for (final _ in zip.chunks(e, maxBytes: maxVerifyBytes)) {}
  }
}

/// Identifies [src] by content without importing it.
Future<({BookFormat format, String why})> detectFormat(File src) =>
    Isolate.run(() {
      String? detected;
      return _typed(() => detected, () {
        final fs = FileSource.open(src);
        try {
          final d = sniff(fs);
          detected = d.format.name;
          return (format: d.format, why: d.why);
        } finally {
          fs.close();
        }
      });
    });

/// The file name without its book extension: the title of last resort.
String titleFromFileName(String path) {
  var name = path.split(RegExp(r'[\\/]')).last;
  final lower = name.toLowerCase();
  for (final ext in const [
    '.fb2.zip',
    '.epub',
    '.fb2',
    '.txt',
    '.mobi',
    '.azw3',
    '.azw',
    '.prc',
    '.pdb',
    '.pdf',
    '.cbz',
    '.zip',
  ]) {
    if (lower.endsWith(ext) && lower.length > ext.length) {
      name = name.substring(0, name.length - ext.length);
      break;
    }
  }
  final t = name.replaceAll('_', ' ').trim();
  return t.isEmpty ? 'Untitled' : t;
}

/// Maps whatever a malformed file makes the parsers throw onto the typed
/// error. "unexpected" in the message marks a path no check caught: the
/// file is still reported as corrupt, and the tests treat it as a bug.
T _typed<T>(String? Function() detected, T Function() f) {
  try {
    return f();
  } on ImportException catch (e) {
    if (e.detected != null || detected() == null) rethrow;
    throw ImportException(e.kind, e.message, detected: detected());
  } on FileSystemException catch (e) {
    throw ImportException(
      ImportErrorKind.io,
      '${e.message} (${e.path})',
      detected: detected(),
    );
  } on XmlException catch (e) {
    throw ImportException(
      ImportErrorKind.corrupt,
      'not well-formed XML: ${e.message}',
      detected: detected(),
    );
  } on FormatException catch (e) {
    throw ImportException(
      ImportErrorKind.corrupt,
      'unexpected FormatException: ${e.message}',
      detected: detected(),
    );
  } on OutOfMemoryError {
    throw ImportException(
      ImportErrorKind.tooLarge,
      'ran out of memory',
      detected: detected(),
    );
  } on Error catch (e) {
    throw ImportException(
      ImportErrorKind.corrupt,
      'unexpected ${e.runtimeType}: $e',
      detected: detected(),
    );
  }
}
