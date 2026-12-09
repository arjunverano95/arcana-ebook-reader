import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/epub/epub_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/pages/cbz_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/pdf/pdf_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmark_button.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmarks_tab.dart';
import 'package:arcana_ebook_reader/reader/sheets/contents_sheet.dart';
import 'package:arcana_ebook_reader/reader/shell/reader_scaffold.dart';
import 'package:arcana_ebook_reader/reader/text/converted_reader_adapter.dart';
import 'package:arcana_ebook_reader/widgets/error_view.dart';
import 'package:material_ui/material_ui.dart';

/// A store action on one book.
typedef _BookAction = Future<DbResult<void>> Function(String id);

/// The renderer for [book], starting at [initial], or null when none reads
/// its format yet. `Books.fileType` holds a [BookFormat] name; each renderer
/// is one case here.
ReaderAdapter? adapterFor(Book book, ReadingPosition? initial) {
  return switch (BookFormat.values.asNameMap()[book.fileType]) {
    BookFormat.epub => EpubReaderAdapter(
      file: File(book.filePath),
      initial: initial,
    ),
    BookFormat.pdf => PdfReaderAdapter(
      file: File(book.filePath),
      initial: initial,
    ),
    BookFormat.cbz => CbzReaderAdapter(
      file: File(book.filePath),
      initial: initial,
    ),
    final BookFormat format
        when ConvertedReaderAdapter.formats.contains(format) =>
      ConvertedReaderAdapter(
        source: File(book.filePath),
        format: format,
        contentHash: book.contentHash,
        converterVersion: book.converterVersion,
        initial: initial,
      ),
    _ => null,
  };
}

/// Opens [book] in the reader, or in an [ErrorView] when it can't be opened:
/// its format has no renderer yet, or its file is missing. It completes when
/// that screen is closed.
///
/// Only the reader path marks the book as opened. Positions are saved through
/// [savePosition], and nothing reloads the library.
///
/// The named parameters are seams for tests. Each defaults to the app's own.
Future<void> openBook(
  Book book, {
  NavigatorState? navigator,
  bool Function(String path)? fileExists,
  Future<DbResult<void>> Function(String id, ReadingPosition position)?
  savePosition,
  Future<DbResult<void>> Function(String id)? markOpened,
  Future<DbResult<void>> Function(String id)? removeBook,
  ReaderAdapter? Function(Book book, ReadingPosition? initial)? adapterFactory,
}) async {
  final NavigatorState nav =
      navigator ?? env.navigation.navigatorKey.currentState!;
  final _BookAction remove = removeBook ?? env.bookstore.deleteBook;

  final ReaderAdapter? adapter = (adapterFactory ?? adapterFor)(
    book,
    ReadingPosition.decode(book.lastReadLocator),
  );
  if (adapter == null) {
    await _showError(nav, book, "Can't open this format yet.", remove);
    return;
  }

  final bool exists = (fileExists ?? _fileExists)(book.filePath);
  if (!exists) {
    adapter.dispose();
    await _showError(nav, book, "This book's file is missing.", remove);
    return;
  }

  unawaited(_markOpened(book.id, markOpened ?? env.bookstore.updateLastRead));

  final Future<DbResult<void>> Function(String, ReadingPosition) save =
      savePosition ?? env.bookstore.savePosition;
  final DatabaseBookmarkStore bookmarks = DatabaseBookmarkStore(
    bookId: book.id,
  );
  late final MaterialPageRoute<void> route;
  route = MaterialPageRoute<void>(
    builder: (BuildContext context) => ReaderScaffold(
      title: book.title,
      adapter: adapter,
      savePosition: (ReadingPosition position) async {
        final DbResult<void> result = await save(book.id, position);
        // Thrown, so the saver reports it and doesn't take it as saved: the
        // same position reported again is saved again.
        if (result is DbFailure<void>) {
          throw Exception('The reading position was not saved: $result');
        }
      },
      onRemove: () => _remove(book, remove, route),
      contentsSlot: contentsSlotFor(bookmarks),
      bookmarkSlot: bookmarkSlotFor(bookmarks),
    ),
  );
  await nav.push(route);
  bookmarks.dispose();
}

bool _fileExists(String path) => File(path).existsSync();

Future<void> _markOpened(String id, _BookAction markOpened) async {
  final DbResult<void> result = await markOpened(id);
  if (result is DbFailure<void>) {
    _report(result, 'while marking a book as opened');
  }
}

Future<void> _showError(
  NavigatorState navigator,
  Book book,
  String message,
  _BookAction removeBook,
) {
  late final MaterialPageRoute<void> route;
  route = MaterialPageRoute<void>(
    builder: (BuildContext context) => ErrorView(
      title: book.title,
      message: message,
      onBack: () => _popIfCurrent(route),
      onRemove: () => _remove(book, removeBook, route),
    ),
  );
  return navigator.push(route);
}

/// Removes [book] and closes [route]. A book that's already gone (notFound)
/// counts as removed. On any other failure the route stays.
Future<void> _remove(
  Book book,
  _BookAction removeBook,
  Route<void> route,
) async {
  final DbResult<void> result = await removeBook(book.id);
  switch (result) {
    case DbOk<void>():
      _popIfCurrent(route);
    case DbFailure<void>(reason: DbFailureReason.notFound):
      _popIfCurrent(route);
    case DbFailure<void>():
      _report(result, 'while removing a book from the library');
  }
}

void _popIfCurrent(Route<void> route) {
  if (route.isCurrent) route.navigator?.pop();
}

void _report(Object failure, String context) {
  FlutterError.reportError(
    FlutterErrorDetails(
      exception: failure,
      library: 'open book',
      context: ErrorDescription(context),
    ),
  );
}
