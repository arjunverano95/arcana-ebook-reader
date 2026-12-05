import 'dart:io';

import 'package:arcana_ebook_reader/database/content_hash.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/pdf/pdf_import_check.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:arcana_ebook_reader/util/log.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// What happened to one picked file.
sealed class ImportOutcome {
  const ImportOutcome(this.fileName);

  final String fileName;
}

/// The file is now a book in the library.
final class ImportAdded extends ImportOutcome {
  const ImportAdded(super.fileName, this.book);

  final Book book;
}

/// A book with the same content is already in the library, whatever the
/// files are called. [existingBookId] is null when the lookup failed.
final class ImportDuplicate extends ImportOutcome {
  const ImportDuplicate(super.fileName, this.existingBookId);

  final String? existingBookId;
}

/// The file was not imported. [reason] is the library's or the system's own
/// message, for the user to read under the [headline].
final class ImportFailed extends ImportOutcome {
  const ImportFailed(super.fileName, this.problem, this.reason);

  final ImportProblem problem;
  final String reason;

  String get headline => switch (problem) {
    ImportProblem.unsupported => "$fileName: this format isn't supported yet",
    ImportProblem.unreadable => "$fileName couldn't be read",
    ImportProblem.protected => '$fileName is protected',
    ImportProblem.notSaved => "$fileName couldn't be saved",
    ImportProblem.unexpected => "$fileName couldn't be imported",
  };
}

/// The failure rows of the release plan's Q1 table.
enum ImportProblem {
  /// E1: a format Arcana does not import.
  unsupported,

  /// E2: empty, cut off, damaged, or not a book at all.
  unreadable,

  /// E3: DRM.
  protected,

  /// E6: the book could not be written to the app's storage.
  notSaved,

  /// E7: anything else.
  unexpected,
}

/// Runs [prepareImport] on a file and puts converted output under [outDir].
typedef PrepareImport = Future<ImportResult> Function(
  File src, {
  required Directory outDir,
});

/// Opens a PDF and reads its page count and cover; throws [ImportException]
/// for one that needs a password or can't be opened.
typedef CheckPdf = Future<PdfImportCheck> Function(File file);

/// Imports picked files one at a time: hash the picked file and look the
/// content up (a null hash skips the lookup), then prepare, check a PDF with
/// [checkPdf], copy into [booksDir], insert. A duplicate is found before
/// anything is converted. Nothing throws out of it: every file comes back as
/// an [ImportOutcome].
class ImportService {
  ImportService({
    required this.booksDir,
    required this.convertedDir,
    this.hashFile = contentHashOfFile,
    this.prepare = prepareImport,
    this.checkPdf = checkPdfImport,
    this.addBook = DatabaseService.addBook,
    this.findBookIdByContentHash = DatabaseService.findBookIdByContentHash,
    this.getBook = DatabaseService.getBook,
  });

  static const _tag = 'ImportService';

  final Directory booksDir;
  final Directory convertedDir;
  final Future<String?> Function(String path) hashFile;
  final PrepareImport prepare;
  final CheckPdf checkPdf;
  final Future<DbResult<void>> Function(Book book) addBook;
  final Future<DbResult<String?>> Function(String hash) findBookIdByContentHash;
  final Future<DbResult<Book>> Function(String id) getBook;

  /// Imports [files] in order, each after the one before. An empty list does
  /// nothing: that is a cancelled picker.
  Future<List<ImportOutcome>> importPicked(List<PlatformFile> files) async {
    final outcomes = <ImportOutcome>[];
    for (final file in files) {
      final path = file.path;
      if (path == null || path.isEmpty) {
        logError(_tag, '${file.name} has no path on this device');
        outcomes.add(
          ImportFailed(
            file.name,
            ImportProblem.unreadable,
            'the file is not stored on this device',
          ),
        );
        continue;
      }
      outcomes.add(await importFile(path, fileName: file.name));
    }
    return outcomes;
  }

  /// Imports the file at [path], which the user knows as [fileName].
  Future<ImportOutcome> importFile(
    String path, {
    required String fileName,
  }) async {
    try {
      return await _import(path, fileName);
    } catch (error, stack) {
      logError(_tag, error, stack);
      return ImportFailed(
        fileName,
        ImportProblem.unexpected,
        _messageOf(error),
      );
    }
  }

  Future<ImportOutcome> _import(String path, String fileName) async {
    // A duplicate is recognised before any conversion. A file that can't be
    // hashed skips the lookup: prepare reports what is wrong with it.
    final hash = await hashFile(path);
    if (hash != null) {
      switch (await findBookIdByContentHash(hash)) {
        case DbOk(value: final existingId?):
          return ImportDuplicate(fileName, existingId);
        case DbOk():
          break;
        case DbFailure(:final reason, :final cause):
          logError(_tag, 'Lookup by content hash failed: $reason $cause');
          return ImportFailed(
            fileName,
            _problemOfDb(reason),
            _dbMessageOf(reason, cause),
          );
      }
    }

    final ImportResult r;
    try {
      r = await prepare(File(path), outDir: convertedDir);
    } on ImportException catch (error) {
      logError(_tag, error);
      return ImportFailed(fileName, _problemOf(error.kind), error.message);
    }

    PdfImportCheck? pdf;
    if (r.format == BookFormat.pdf) {
      try {
        pdf = await checkPdf(File(path));
      } on ImportException catch (error) {
        logError(_tag, error);
        return ImportFailed(fileName, _problemOf(error.kind), error.message);
      }
    }

    final id = const Uuid().v4();
    final copy = File(
      p.join(booksDir.path, '$id${p.extension(fileName).toLowerCase()}'),
    );
    try {
      await booksDir.create(recursive: true);
      await File(path).copy(copy.path);
    } catch (error, stack) {
      logError(_tag, error, stack);
      await _discard(r, copy);
      return ImportFailed(fileName, ImportProblem.notSaved, _messageOf(error));
    }

    final metadata = r.metadata;
    final book = Book(
      id: id,
      title: metadata.title,
      author: metadata.authors.isEmpty
          ? 'Unknown author'
          : metadata.authors.join(', '),
      addedDate: DateTime.now(),
      isFavorite: 0,
      filePath: copy.path,
      fileType: r.format.name,
      fileSize: r.sourceBytes,
      lastReadLocator: '',
      coverImageData: metadata.cover ?? pdf?.cover ?? const <int>[],
      totalPages: metadata.pageCount ?? pdf?.pageCount,
      description: metadata.description,
      publisher: metadata.publisher,
      language: metadata.language,
      contentHash: r.sha256,
      converterVersion: r.converterVersion,
    );

    DbResult<void> added;
    try {
      added = await addBook(book);
    } catch (error) {
      added = DbFailure(dbFailureReasonOf(error), error);
    }
    switch (added) {
      case DbOk():
        return ImportAdded(fileName, book);
      case DbFailure(reason: DbFailureReason.duplicate):
        await _deleteQuietly(copy);
        final existing = await findBookIdByContentHash(r.sha256);
        final existingId = existing is DbOk<String?> ? existing.value : null;
        await _dropDuplicateOutput(r, existingId);
        return ImportDuplicate(fileName, existingId);
      case DbFailure(:final reason, :final cause):
        logError(_tag, 'Adding the book failed: $reason $cause');
        await _discard(r, copy);
        return ImportFailed(
          fileName,
          _problemOfDb(reason),
          _dbMessageOf(reason, cause),
        );
    }
  }

  /// Removes the converted output a duplicate found at the insert just wrote,
  /// unless it is the file the existing book already uses. The path is named by hash and
  /// converter version, so it is the same file exactly when the existing
  /// book's converter version matches. A book that can't be read keeps the
  /// file: an orphan costs less than the file of a live book.
  Future<void> _dropDuplicateOutput(ImportResult r, String? existingId) async {
    final version = r.converterVersion;
    if (!r.converted || version == null || existingId == null) return;
    final existing = await getBook(existingId);
    if (existing is! DbOk<Book>) return;
    if (existing.value.converterVersion == version) return;
    await _deleteQuietly(
      File(convertedPathFor(r.sha256, version, booksDir: convertedDir.path)),
    );
  }

  /// Deletes the copy and, when [r] converted the book, the converted output.
  /// Only for a book no row holds: the lookup ruled that out.
  Future<void> _discard(ImportResult r, File copy) async {
    await _deleteQuietly(copy);
    if (r.converted) await _deleteQuietly(File(r.readablePath));
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (error) {
      logError(_tag, 'Could not delete ${file.path}: $error');
    }
  }

  static ImportProblem _problemOf(ImportErrorKind kind) => switch (kind) {
    ImportErrorKind.empty ||
    ImportErrorKind.truncated ||
    ImportErrorKind.corrupt ||
    ImportErrorKind.unknownFormat ||
    ImportErrorKind.tooLarge => ImportProblem.unreadable,
    ImportErrorKind.unsupportedFormat ||
    ImportErrorKind.unsupportedCompression => ImportProblem.unsupported,
    ImportErrorKind.drmProtected => ImportProblem.protected,
    ImportErrorKind.io => ImportProblem.notSaved,
  };

  static ImportProblem _problemOfDb(DbFailureReason reason) =>
      reason == DbFailureReason.unavailable
      ? ImportProblem.notSaved
      : ImportProblem.unexpected;

  static String _dbMessageOf(DbFailureReason reason, Object? cause) =>
      cause == null ? reason.name : _messageOf(cause);

  static String _messageOf(Object error) => switch (error) {
    ImportException(:final message) => message,
    FileSystemException(:final message, :final osError?) =>
      '$message (${osError.message})',
    FileSystemException(:final message) => message,
    _ => error.toString(),
  };
}
