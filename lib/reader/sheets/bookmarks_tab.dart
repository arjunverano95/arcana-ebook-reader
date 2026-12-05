import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// One book's bookmarks. The Bookmarks tab and the top bar's bookmark button
/// share one, so they agree after an add or a delete.
///
/// Every call gives a [DbResult] and never throws. An implementation calls
/// [notifyListeners] after a successful [add] or [remove], and only then.
abstract class BookmarkStore extends ChangeNotifier {
  /// The book's bookmarks, newest first.
  Future<DbResult<List<Bookmark>>> list();

  /// The bookmark at the same place as [position], or null.
  Future<DbResult<Bookmark?>> at(ReadingPosition position);

  /// Adds a bookmark at [position] and gives its id.
  Future<DbResult<int>> add(ReadingPosition position, {required String title});

  Future<DbResult<void>> remove(int id);
}

/// A [BookmarkStore] over the A1 DAO for [bookId].
///
/// The database is resolved inside each guarded call, so one that was never
/// initialised (the reader tests) is a [DbFailure], never a throw.
class DatabaseBookmarkStore extends BookmarkStore {
  DatabaseBookmarkStore({
    required this.bookId,
    AppDatabase Function()? database,
  }) : _database = database ?? _appDatabase;

  final String bookId;
  final AppDatabase Function() _database;
  bool _disposed = false;

  static AppDatabase _appDatabase() => DatabaseService.database;

  @override
  Future<DbResult<List<Bookmark>>> list() =>
      guardDb(() => _database().bookmarksFor(bookId));

  @override
  Future<DbResult<Bookmark?>> at(ReadingPosition position) =>
      guardDb(() => _database().bookmarkAt(bookId, position));

  @override
  Future<DbResult<int>> add(
    ReadingPosition position, {
    required String title,
  }) async {
    final DbResult<int> result = _flatten(
      await guardDb(
        () async => _database().addBookmark(
          bookId: bookId,
          position: position,
          title: title,
        ),
      ),
    );
    if (result is DbOk<int>) _notify();
    return result;
  }

  @override
  Future<DbResult<void>> remove(int id) async {
    final DbResult<void> result = _flatten(
      await guardDb(() async => _database().removeBookmark(id)),
    );
    if (result is DbOk<void>) _notify();
    return result;
  }

  // A write can finish after the reader is gone.
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

DbResult<T> _flatten<T>(DbResult<DbResult<T>> result) {
  return switch (result) {
    DbOk<DbResult<T>>(:final DbResult<T> value) => value,
    DbFailure<DbResult<T>>(
      :final DbFailureReason reason,
      :final Object? cause,
    ) =>
      DbFailure<T>(reason, cause),
  };
}

/// The title stored for a bookmark taken at [progress]: its chapter, or ''.
String bookmarkTitleFor(ReaderProgress? progress) {
  return progress?.chapterTitle?.trim() ?? '';
}

/// The row's title: the stored title, or "Page n of N" for a page bookmark
/// without one.
String bookmarkHeading(Bookmark bookmark) {
  final String title = bookmark.title.trim();
  if (title.isNotEmpty) return title;
  return _pageLabel(ReadingPosition.decode(bookmark.locator)) ?? 'Bookmark';
}

/// The row's quiet line: the page (page positions, unless the heading is
/// already the page), the percentage and the date, joined with " · ".
String bookmarkDetails(Bookmark bookmark) {
  final ReadingPosition? position = ReadingPosition.decode(bookmark.locator);
  final String? page = _pageLabel(position);
  final double? total = position?.totalProgression;
  final List<String> parts = <String>[
    if (page != null && page != bookmarkHeading(bookmark)) page,
    if (total != null) '${(total * 100).round()}%',
    formatBookmarkDate(bookmark.createdAt),
  ];
  return parts.join(' · ');
}

/// [date] as "5 Dec 2026".
String formatBookmarkDate(DateTime date) {
  return '${date.day} ${_months[date.month - 1]} ${date.year}';
}

const List<String> _months = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String? _pageLabel(ReadingPosition? position) {
  if (position == null || position.kind != ReadingPositionKind.page) {
    return null;
  }
  return 'Page ${position.page} of ${position.pageCount}';
}

enum _Load { loading, failed, loaded }

enum _RowAction { delete }

/// The Bookmarks tab: the store's bookmarks, newest first. A tap opens one, a
/// swipe or the row's menu deletes it. It reloads whenever the store notifies.
class BookmarksTab extends StatefulWidget {
  const BookmarksTab({super.key, required this.store, required this.onOpen});

  final BookmarkStore store;

  /// Called with the bookmark's position when its row is tapped.
  final ValueChanged<ReadingPosition> onOpen;

  @override
  State<BookmarksTab> createState() => _BookmarksTabState();
}

class _BookmarksTabState extends State<BookmarksTab> {
  _Load _load = _Load.loading;
  List<Bookmark> _bookmarks = const <Bookmark>[];
  int _generation = 0;

  /// Bumped when a swiped row comes back, so it is built afresh. A Dismissible
  /// that was dismissed can't be reused.
  int _revival = 0;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(BookmarksTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store == widget.store) return;
    oldWidget.store.removeListener(_reload);
    widget.store.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    super.dispose();
  }

  /// Loads the list. An older load finishing after a newer one is dropped.
  Future<void> _reload() async {
    final int generation = ++_generation;
    final DbResult<List<Bookmark>> result = await widget.store.list();
    if (!mounted || generation != _generation) return;
    setState(() {
      switch (result) {
        case DbOk<List<Bookmark>>(:final List<Bookmark> value):
          _bookmarks = value;
          _load = _Load.loaded;
        case DbFailure<List<Bookmark>>():
          _load = _Load.failed;
      }
    });
  }

  void _retry() {
    setState(() => _load = _Load.loading);
    _reload();
  }

  Future<void> _delete(Bookmark bookmark) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final DbResult<void> result = await widget.store.remove(bookmark.id);
    if (result is! DbFailure<void>) return;
    if (messenger != null && messenger.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text("The bookmark couldn't be deleted.")),
      );
    }
    // A swiped row has already left the list: bring it back.
    if (!mounted) return;
    _revival++;
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    switch (_load) {
      case _Load.loading:
        return const Center(child: CircularProgressIndicator());
      case _Load.failed:
        return _LoadFailed(onRetry: _retry);
      case _Load.loaded:
        if (_bookmarks.isEmpty) return const _EmptyBookmarks();
        return ListView.builder(
          itemCount: _bookmarks.length,
          itemBuilder: (BuildContext context, int index) {
            final Bookmark bookmark = _bookmarks[index];
            return _BookmarkRow(
              key: ValueKey<(int, int)>((bookmark.id, _revival)),
              bookmark: bookmark,
              onOpen: widget.onOpen,
              onSwiped: () {
                setState(
                  () => _bookmarks = <Bookmark>[
                    for (final Bookmark b in _bookmarks)
                      if (b.id != bookmark.id) b,
                  ],
                );
                _delete(bookmark);
              },
              onDelete: () => _delete(bookmark),
            );
          },
        );
    }
  }
}

class _BookmarkRow extends StatelessWidget {
  const _BookmarkRow({
    super.key,
    required this.bookmark,
    required this.onOpen,
    required this.onSwiped,
    required this.onDelete,
  });

  final Bookmark bookmark;
  final ValueChanged<ReadingPosition> onOpen;
  final VoidCallback onSwiped;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Spacing space = context.space;
    final ReadingPosition? position = ReadingPosition.decode(bookmark.locator);

    Widget swipeBackground(Alignment alignment) {
      return ColoredBox(
        color: colors.errorContainer,
        child: Align(
          alignment: alignment,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: space.md),
            child: Icon(Icons.delete_outline, color: colors.onErrorContainer),
          ),
        ),
      );
    }

    return Dismissible(
      key: ValueKey<int>(bookmark.id),
      background: swipeBackground(Alignment.centerLeft),
      secondaryBackground: swipeBackground(Alignment.centerRight),
      onDismissed: (DismissDirection _) => onSwiped(),
      child: ListTile(
        title: Text(
          bookmarkHeading(bookmark),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          bookmarkDetails(bookmark),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        onTap: position == null ? null : () => onOpen(position),
        trailing: PopupMenuButton<_RowAction>(
          tooltip: 'Bookmark options',
          onSelected: (_) => onDelete(),
          itemBuilder: (BuildContext context) => <PopupMenuEntry<_RowAction>>[
            const PopupMenuItem<_RowAction>(
              value: _RowAction.delete,
              child: Text('Delete'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyBookmarks extends StatelessWidget {
  const _EmptyBookmarks();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(space.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              'No bookmarks yet',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            SizedBox(height: space.xs),
            Text(
              'Tap the bookmark button at the top of the page to add one.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadFailed extends StatelessWidget {
  const _LoadFailed({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final Spacing space = context.space;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(space.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              "Bookmarks couldn't be loaded.",
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            SizedBox(height: space.xs),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
