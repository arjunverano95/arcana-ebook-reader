import 'dart:async';

import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/sheets/bookmarks_tab.dart';
import 'package:arcana_ebook_reader/reader/shell/reader_scaffold.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// How far a nested Contents entry is indented per level.
const double _indentPerLevel = 16;

/// The reader scaffold's Contents slot: a button that opens the Contents and
/// Bookmarks sheet over [store].
ReaderSlotBuilder contentsSlotFor(BookmarkStore store) {
  return (
    BuildContext context,
    ReaderAdapter adapter,
    ReaderProgress? progress,
  ) {
    return ContentsButton(adapter: adapter, progress: progress, store: store);
  };
}

/// The top bar's Contents button. It is always enabled: the Contents can be
/// browsed before the reader has a position.
class ContentsButton extends StatelessWidget {
  const ContentsButton({
    super.key,
    required this.adapter,
    required this.progress,
    required this.store,
  });

  final ReaderAdapter adapter;
  final ReaderProgress? progress;
  final BookmarkStore store;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Contents and bookmarks',
      icon: const Icon(Icons.toc),
      onPressed: () => showContentsSheet(
        context,
        adapter: adapter,
        progress: progress,
        store: store,
      ),
    );
  }
}

/// Opens the Contents and Bookmarks sheet. Opening an entry or a bookmark
/// closes the sheet and calls [ReaderAdapter.goTo].
Future<void> showContentsSheet(
  BuildContext context, {
  required ReaderAdapter adapter,
  required ReaderProgress? progress,
  required BookmarkStore store,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (BuildContext sheetContext) {
      void open(ReadingPosition position) {
        Navigator.of(sheetContext).pop();
        unawaited(adapter.goTo(position));
      }

      // The sheet's own messenger, so a SnackBar from the Bookmarks tab shows
      // over the sheet and not behind its barrier.
      // The sheet is 3/4 of the screen high, drag handle included.
      return SizedBox(
        height:
            MediaQuery.sizeOf(sheetContext).height * 0.75 -
            kMinInteractiveDimension,
        child: ScaffoldMessenger(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: ContentsSheet(
              adapter: adapter,
              progress: progress,
              store: store,
              onOpen: open,
            ),
          ),
        ),
      );
    },
  );
}

/// The entries of [entries] in reading order, each with its depth: a parent
/// before its children, depth-first.
List<(ContentsEntry, int)> flattenContents(List<ContentsEntry> entries) {
  final List<(ContentsEntry, int)> flat = <(ContentsEntry, int)>[];
  void visit(List<ContentsEntry> level, int depth) {
    for (final ContentsEntry entry in level) {
      flat.add((entry, depth));
      visit(entry.children, depth + 1);
    }
  }

  visit(entries, 0);
  return flat;
}

/// The index in [flat] (as [flattenContents] gives it, depths dropped) of the
/// entry the reader is in, or null when none can be told.
///
/// - Page positions: of the entries whose target page is at or before the
///   current page, the one with the greatest target page; on a tie, the last.
/// - EPUB positions: the last entry whose target names the same file as the
///   position's href, else the last entry titled like the chapter.
int? currentContentsIndex(List<ContentsEntry> flat, ReaderProgress? progress) {
  if (progress == null) return null;
  final ReadingPosition position = progress.position;

  if (position.kind == ReadingPositionKind.page) {
    final int? page = position.page;
    if (page == null) return null;
    int? best;
    int bestPage = 0;
    for (int i = 0; i < flat.length; i++) {
      final ReadingPosition target = flat[i].target;
      final int? targetPage = target.page;
      if (target.kind != ReadingPositionKind.page || targetPage == null) {
        continue;
      }
      if (targetPage > page) continue;
      if (best == null || targetPage >= bestPage) {
        best = i;
        bestPage = targetPage;
      }
    }
    return best;
  }

  final String? href = _withoutFragment(position.href);
  if (href != null) {
    int? found;
    for (int i = 0; i < flat.length; i++) {
      final ReadingPosition target = flat[i].target;
      if (target.kind != ReadingPositionKind.epub) continue;
      final String? other = _withoutFragment(target.href);
      if (other != null && _sameFile(href, other)) found = i;
    }
    if (found != null) return found;
  }

  final String title = progress.chapterTitle?.trim() ?? '';
  if (title.isEmpty) return null;
  int? found;
  for (int i = 0; i < flat.length; i++) {
    if (flat[i].title.trim() == title) found = i;
  }
  return found;
}

/// [href] without its `#fragment`, or null when nothing is left.
String? _withoutFragment(String? href) {
  if (href == null) return null;
  final int hash = href.indexOf('#');
  final String path = (hash < 0 ? href : href.substring(0, hash)).trim();
  return path.isEmpty ? null : path;
}

/// Equal, or one ends with "/" and the other: the base path differs between
/// the reader's locations and the table of contents.
bool _sameFile(String a, String b) {
  return a == b || a.endsWith('/$b') || b.endsWith('/$a');
}

/// The sheet's content. With a table of contents it has two tabs, Contents and
/// Bookmarks; without one (or when it can't be read) only Bookmarks.
class ContentsSheet extends StatefulWidget {
  const ContentsSheet({
    super.key,
    required this.adapter,
    required this.progress,
    required this.store,
    required this.onOpen,
  });

  final ReaderAdapter adapter;
  final ReaderProgress? progress;
  final BookmarkStore store;

  /// Called with the place to go to, for a Contents entry or a bookmark.
  final ValueChanged<ReadingPosition> onOpen;

  @override
  State<ContentsSheet> createState() => _ContentsSheetState();
}

class _ContentsSheetState extends State<ContentsSheet> {
  bool _loading = true;
  List<(ContentsEntry, int)> _flat = const <(ContentsEntry, int)>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<ContentsEntry> entries;
    try {
      entries = await widget.adapter.contents();
    } catch (_) {
      // The adapters turn their own failures into [], so a throw is no TOC.
      entries = const <ContentsEntry>[];
    }
    if (!mounted) return;
    setState(() {
      _flat = flattenContents(entries);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());

    final Widget bookmarks = BookmarksTab(
      store: widget.store,
      onOpen: widget.onOpen,
    );

    if (_flat.isEmpty) {
      final Spacing space = context.space;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: space.md,
              vertical: space.xs,
            ),
            child: Text(
              'Bookmarks',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Expanded(child: bookmarks),
        ],
      );
    }

    final List<ContentsEntry> flatEntries = <ContentsEntry>[
      for (final (ContentsEntry entry, int _) in _flat) entry,
    ];
    return DefaultTabController(
      length: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const TabBar(
            tabs: <Widget>[
              Tab(text: 'Contents'),
              Tab(text: 'Bookmarks'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: <Widget>[
                _ContentsList(
                  entries: _flat,
                  current: currentContentsIndex(flatEntries, widget.progress),
                  onOpen: widget.onOpen,
                ),
                bookmarks,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The Contents list. The current entry is selected and marked, and scrolled
/// into view once the list is first laid out.
class _ContentsList extends StatefulWidget {
  const _ContentsList({
    required this.entries,
    required this.current,
    required this.onOpen,
  });

  final List<(ContentsEntry, int)> entries;
  final int? current;
  final ValueChanged<ReadingPosition> onOpen;

  @override
  State<_ContentsList> createState() => _ContentsListState();
}

class _ContentsListState extends State<_ContentsList> {
  final GlobalKey _currentKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? target = _currentKey.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(target, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    final Spacing space = context.space;
    return SingleChildScrollView(
      child: Column(
        children: <Widget>[
          for (int i = 0; i < widget.entries.length; i++)
            _row(space, i, widget.entries[i].$1, widget.entries[i].$2),
        ],
      ),
    );
  }

  Widget _row(Spacing space, int index, ContentsEntry entry, int depth) {
    final bool current = index == widget.current;
    final String title = entry.title.trim();
    return ListTile(
      key: current ? _currentKey : null,
      selected: current,
      contentPadding: EdgeInsetsDirectional.only(
        start: space.md + depth * _indentPerLevel,
        end: space.md,
      ),
      // Every row has the leading space, so the titles stay aligned.
      leading: current
          ? const Icon(Icons.chevron_right)
          : const SizedBox(width: 24, height: 24),
      title: Text(
        title.isEmpty ? 'Untitled' : title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => widget.onOpen(entry.target),
    );
  }
}
