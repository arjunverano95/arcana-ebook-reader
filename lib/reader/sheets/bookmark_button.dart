import 'package:arcana_ebook_reader/database/database.dart';
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmarks_tab.dart';
import 'package:arcana_ebook_reader/reader/shell/reader_scaffold.dart';
import 'package:material_ui/material_ui.dart';

/// The top bar's bookmark button: it adds a bookmark at the current place, or
/// removes the one there. Its icon is filled while the place is bookmarked.
///
/// It is disabled until the reader has a position. A failed read of the
/// bookmark shows the outline icon.
class BookmarkButton extends StatefulWidget {
  const BookmarkButton({
    super.key,
    required this.store,
    required this.progress,
  });

  final BookmarkStore store;
  final ReaderProgress? progress;

  @override
  State<BookmarkButton> createState() => _BookmarkButtonState();
}

class _BookmarkButtonState extends State<BookmarkButton> {
  Bookmark? _bookmark;
  int _query = 0;
  bool _writing = false;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_refresh);
    _refresh();
  }

  @override
  void didUpdateWidget(BookmarkButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool storeChanged = oldWidget.store != widget.store;
    if (storeChanged) {
      oldWidget.store.removeListener(_refresh);
      widget.store.addListener(_refresh);
    }
    if (storeChanged || !_samePlace(oldWidget.progress, widget.progress)) {
      // The old place's bookmark says nothing about the new one.
      _bookmark = null;
      _refresh();
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_refresh);
    super.dispose();
  }

  static bool _samePlace(ReaderProgress? a, ReaderProgress? b) {
    if (a == null || b == null) return a == b;
    return a.position.samePlace(b.position);
  }

  /// Looks up the bookmark at the current place. An older query finishing
  /// after a newer one is dropped.
  Future<void> _refresh() async {
    final ReadingPosition? position = widget.progress?.position;
    final int query = ++_query;
    if (position == null) {
      if (_bookmark != null) setState(() => _bookmark = null);
      return;
    }
    final DbResult<Bookmark?> result = await widget.store.at(position);
    if (!mounted || query != _query) return;
    final Bookmark? found = switch (result) {
      DbOk<Bookmark?>(:final Bookmark? value) => value,
      DbFailure<Bookmark?>() => null,
    };
    if (found?.id != _bookmark?.id) setState(() => _bookmark = found);
  }

  Future<void> _toggle() async {
    final ReaderProgress? progress = widget.progress;
    if (progress == null || _writing) return;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final Bookmark? existing = _bookmark;
    _writing = true;
    try {
      final DbResult<void> result = existing != null
          ? await widget.store.remove(existing.id)
          : await widget.store.add(
              progress.position,
              title: bookmarkTitleFor(progress),
            );
      if (result is DbFailure<void> && messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              existing != null
                  ? "The bookmark couldn't be removed."
                  : "The bookmark couldn't be saved.",
            ),
          ),
        );
      }
    } finally {
      _writing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool bookmarked = _bookmark != null;
    return IconButton(
      tooltip: bookmarked ? 'Remove bookmark' : 'Add bookmark',
      icon: Icon(bookmarked ? Icons.bookmark : Icons.bookmark_border),
      onPressed: widget.progress == null ? null : _toggle,
    );
  }
}

/// The reader scaffold's bookmark slot, over [store].
ReaderSlotBuilder bookmarkSlotFor(BookmarkStore store) {
  return (
    BuildContext context,
    ReaderAdapter adapter,
    ReaderProgress? progress,
  ) {
    return BookmarkButton(store: store, progress: progress);
  };
}
