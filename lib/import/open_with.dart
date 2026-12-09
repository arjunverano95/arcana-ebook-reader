import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/import/library_dirs.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:arcana_ebook_reader/util/log.dart';
import 'package:arcana_ebook_reader/widgets/ebookReader.dart';
import 'package:arcana_ebook_reader/widgets/loading_overlay.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

const _tag = 'openWith';

/// The platform channel MainActivity answers on. Dart asks for
/// `getInitialFile`; Kotlin pushes `openFile` for a file that arrives while
/// the app is running.
const openWithChannelName = 'com.waicolle.arcanareader/open_with';

const _unknownName = 'This file';

/// A file another app opened with Arcana, already copied into the cache by
/// the Android side. [path] is null exactly when [error] is set.
class OpenWithFile {
  const OpenWithFile({
    this.path,
    required this.name,
    this.mimeType,
    this.error,
  });

  /// Reads the channel's map. A map that is missing a field, or is not a map
  /// at all, still gives a file: one that [OpenWithHandler] reports as unreadable.
  factory OpenWithFile.fromMap(Object? raw) {
    if (raw is! Map) {
      return const OpenWithFile(name: _unknownName, error: 'malformed message');
    }
    final rawPath = raw['path'];
    final rawName = raw['name'];
    final rawMime = raw['mimeType'];
    final rawError = raw['error'];
    final path = rawPath is String && rawPath.isNotEmpty ? rawPath : null;
    final name = rawName is String && rawName.trim().isNotEmpty
        ? rawName
        : (path != null ? p.basename(path) : _unknownName);
    return OpenWithFile(
      path: path,
      name: name,
      mimeType: rawMime is String ? rawMime : null,
      error: rawError?.toString(),
    );
  }

  final String? path;
  final String name;
  final String? mimeType;
  final String? error;
}

/// Imports the files other apps open with Arcana, one at a time in arrival
/// order, and opens the book. A failure is one SnackBar line. Nothing throws
/// to the caller.
///
/// The named parameters are seams for tests. Each defaults to the app's own.
class OpenWithHandler {
  OpenWithHandler({
    Future<ImportOutcome> Function(String path, {required String fileName})?
    importFile,
    Future<DbResult<Book>> Function(String id)? getBook,
    Future<void> Function(Book book)? open,
    NavigatorState? Function()? navigator,
    this._showMessage,
    Future<void> Function(String path)? deleteCopy,
  }) : _importFile = importFile ?? _importWithAppService,
       _getBook = getBook ?? DatabaseService.getBook,
       _open = open ?? readEbook,
       _navigator = navigator ?? _appNavigator,
       _deleteCopy = deleteCopy ?? _deleteCopyQuietly;

  final Future<ImportOutcome> Function(String path, {required String fileName})
  _importFile;
  final Future<DbResult<Book>> Function(String id) _getBook;
  final Future<void> Function(Book book) _open;
  final NavigatorState? Function() _navigator;
  final void Function(String message)? _showMessage;
  final Future<void> Function(String path) _deleteCopy;

  Future<void> _tail = Future<void>.value();

  /// Queues [file] behind the ones before it. The future completes when this
  /// file is handled, and never with an error.
  Future<void> handle(OpenWithFile file) {
    final run = _tail.then((_) => _handleOne(file));
    _tail = run;
    return run;
  }

  Future<void> _handleOne(OpenWithFile file) async {
    final path = file.path;
    try {
      if (file.error != null || path == null) {
        final reason = file.error ?? 'the file was not copied';
        logError(_tag, 'The copy failed: $reason');
        _say(
          ImportFailed(file.name, ImportProblem.unreadable, reason).headline,
        );
        return;
      }
      // The loader covers the import and, for a duplicate, the fetch of the
      // existing book. It is down before the book opens or a message shows.
      final work = await _withLoader(() => _importAndFetch(path, file.name));
      final outcome = work.outcome;
      switch (outcome) {
        case ImportAdded(:final book):
          _openBook(book);
        case ImportDuplicate():
          _openExisting(outcome, work.existing);
        case ImportFailed(:final reason):
          logError(_tag, 'The import failed: $reason');
          _say(outcome.headline);
      }
    } catch (error, stack) {
      logError(_tag, error, stack);
    } finally {
      if (path != null) await _cleanUp(path);
    }
  }

  /// The slow part of one file: the import and, for a duplicate with an id,
  /// the fetch of the book already in the library.
  Future<_Work> _importAndFetch(String path, String fileName) async {
    final outcome = await _importFile(path, fileName: fileName);
    if (outcome case ImportDuplicate(:final existingBookId?)) {
      return _Work(outcome, await _getBook(existingBookId));
    }
    return _Work(outcome, null);
  }

  /// Runs [work] under the app's full-screen loader. With no navigator there
  /// is nothing to show it on, so the work runs without it.
  Future<T> _withLoader<T>(Future<T> Function() work) {
    final navigator = _navigator();
    if (navigator == null) {
      logError(_tag, 'No navigator to show the loader on');
      return work();
    }
    return LoadingOverlay.of(navigator.context).during(work());
  }

  void _openExisting(ImportDuplicate outcome, DbResult<Book>? result) {
    if (result != null) {
      if (result case DbOk<Book>(:final value)) {
        _openBook(value);
        return;
      }
      logError(
        _tag,
        'The book already in the library could not be read: $result',
      );
    }
    _say('${outcome.fileName} is already in your library');
  }

  /// Goes back to the first route, so back from the book lands on the
  /// library, then starts the reader. The reader's future completes when the
  /// reader closes, so the queue does not wait on it: the next file would
  /// otherwise wait behind a book the user is reading.
  void _openBook(Book book) {
    final navigator = _navigator();
    if (navigator == null) {
      logError(_tag, 'No navigator to open the book on');
      return;
    }
    navigator.popUntil((route) => route.isFirst);
    unawaited(_openQuietly(book));
  }

  Future<void> _openQuietly(Book book) async {
    try {
      await _open(book);
    } catch (error, stack) {
      logError(_tag, error, stack);
    }
  }

  void _say(String message) {
    final custom = _showMessage;
    if (custom != null) {
      custom(message);
      return;
    }
    final navigator = _navigator();
    final messenger = navigator == null
        ? null
        : ScaffoldMessenger.maybeOf(navigator.context);
    if (messenger == null) {
      logError(_tag, 'No place to show a message');
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _cleanUp(String path) async {
    try {
      await _deleteCopy(path);
    } catch (error) {
      logError(_tag, 'Could not delete the cache copy: $error');
    }
  }
}

/// What the loader waits on for one file: the outcome, and the existing book
/// when the outcome is a duplicate with an id.
class _Work {
  const _Work(this.outcome, this.existing);

  final ImportOutcome outcome;
  final DbResult<Book>? existing;
}

NavigatorState? _appNavigator() => env.navigation.navigatorKey.currentState;

Future<ImportOutcome> _importWithAppService(
  String path, {
  required String fileName,
}) async {
  final service = ImportService(
    booksDir: await booksDirectory(),
    convertedDir: await convertedDirectory(),
    addBook: env.bookstore.addBook,
  );
  return service.importFile(path, fileName: fileName);
}

/// Deletes the cache copy and the folder Kotlin made for it. The folder goes
/// only when it is empty.
Future<void> _deleteCopyQuietly(String path) async {
  final file = File(path);
  try {
    if (await file.exists()) await file.delete();
    final folder = file.parent;
    if (await folder.exists()) await folder.delete();
  } catch (error) {
    logError(_tag, 'Could not delete the cache copy: $error');
  }
}

/// Starts "Open with" on Android. It registers the handler for files that
/// arrive while the app runs, waits for the first frame so the navigator
/// exists, then asks for the file the app was started with.
///
/// It does nothing, and never throws, where the channel has no platform side
/// (tests, other platforms) or the platform side fails.
Future<void> startOpenWith({
  MethodChannel? channel,
  OpenWithHandler? handler,
}) async {
  try {
    final openWith = channel ?? const MethodChannel(openWithChannelName);
    final files = handler ?? OpenWithHandler();
    openWith.setMethodCallHandler((call) async {
      if (call.method == 'openFile') {
        unawaited(files.handle(OpenWithFile.fromMap(call.arguments)));
      }
      return null;
    });
    await WidgetsBinding.instance.endOfFrame;
    final initial = await openWith.invokeMethod<Object?>('getInitialFile');
    if (initial != null) {
      unawaited(files.handle(OpenWithFile.fromMap(initial)));
    }
  } on MissingPluginException {
    logInfo(_tag, 'No platform side for Open with');
  } on PlatformException catch (error) {
    logError(_tag, error);
  } catch (error, stack) {
    logError(_tag, error, stack);
  }
}
