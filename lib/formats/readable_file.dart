import 'dart:io';

import 'registry.dart';
import 'src/prepare.dart';

/// The path of the readable file of a book, converting it again when a
/// converted book's file is gone (cleared storage, a lost cache).
///
/// When [contentHash] and [converterVersion] are both known and the file at
/// `convertedPathFor(contentHash, converterVersion, booksDir: outDir.path)`
/// exists, that path is returned and [source] is never read. Otherwise [source]
/// is imported again with [prepareImport] and its `readablePath` returned.
///
/// The converter is deterministic, so a rebuilt EPUB is byte-identical to the
/// one the import wrote and a saved reading position (a CFI) still points at the
/// same text. The encoding a reader picked for a TXT or PalmDOC book lives only
/// in that file: a rebuild guesses the encoding again.
///
/// Throws [ImportException] as [prepareImport] does; a missing [source] is
/// [ImportErrorKind.io].
Future<String> ensureConverted(
  File source, {
  required String? contentHash,
  required int? converterVersion,
  required Directory outDir,
}) async {
  if (contentHash != null && converterVersion != null) {
    final path = convertedPathFor(
      contentHash,
      converterVersion,
      booksDir: outDir.path,
    );
    if (File(path).existsSync()) return path;
  }
  return (await prepareImport(source, outDir: outDir)).readablePath;
}
