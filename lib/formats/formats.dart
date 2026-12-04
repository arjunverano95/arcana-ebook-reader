/// Arcana import formats: detect a book by its bytes, hash it, read its
/// metadata, and convert it to EPUB 3 when the reader needs that. Pure Dart:
/// no Flutter import, so it runs in any isolate and in `dart test`.
///
/// ```dart
/// final r = await prepareImport(File(picked), outDir: Directory(libraryDir));
/// // r.formatId (what Books.fileType stores), r.metadata.title, r.metadata.cover,
/// // r.sha256 (duplicate key), r.readablePath + r.reader (which viewer opens it)
/// ```
library;

export 'registry.dart'
    show
        FormatEntry,
        FormatHandler,
        FormatIds,
        FormatInput,
        HandlerResult,
        convertedPathFor,
        converterVersion,
        detect,
        ensureFormatEnabled,
        entryForFormat,
        formatIdOf,
        formatRegistry,
        isFormatEnabled,
        v1Formats;
export 'src/errors.dart' show ImportErrorKind, ImportException;
export 'src/model.dart' show BookFormat, BookMetadata, ImportResult, NavPoint, ReaderKind;
export 'src/prepare.dart' show detectFormat, prepareImport, prepareImportSync, titleFromFileName;
