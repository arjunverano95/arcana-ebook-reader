import 'dart:async';
import 'dart:math' as math;

import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/book_actions_sheet.dart';
import 'package:arcana_ebook_reader/widgets/book_card.dart';
import 'package:arcana_ebook_reader/widgets/ebookReader.dart';
import 'package:arcana_ebook_reader/widgets/importBooks.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:material_ui/material_ui.dart';

/// Which books the Library lists.
enum LibraryFilter { all, favorites }

/// The widest a grid cell is aimed at, in logical pixels. A phone gets two
/// columns, and a wider screen gets more.
const double _gridCellTarget = 180;

/// How many skeleton tiles stand in for the books while they load.
const int _skeletonCount = 6;

/// The user's books: a cover grid or a list, with search, a sort menu, an
/// All / Favorites filter and an Import button.
///
/// The named parameters after the filter are seams for tests. Each defaults to
/// the app's own.
class Library extends StatefulWidget {
  const Library({
    super.key,
    this.initialFilter = LibraryFilter.all,
    this.store,
    this.prefs,
    this.openBook,
    this.importBooks,
    this.searchFocusNode,
  });

  /// The filter the Library opens on. It isn't saved.
  final LibraryFilter initialFilter;

  final Bookstore? store;
  final AppPrefs? prefs;
  final Future<void> Function(Book book)? openBook;
  final Future<void> Function()? importBooks;

  /// Focus for the search field, so the app shell can focus it from Home.
  final FocusNode? searchFocusNode;

  @override
  State<Library> createState() => _LibraryState();
}

class _LibraryState extends State<Library> {
  late final TextEditingController _search;
  late LibraryFilter _filter;
  late LibraryView _view;
  late LibrarySort _sort;

  Bookstore get _store => widget.store ?? env.bookstore;
  AppPrefs get _prefs => widget.prefs ?? env.prefs;

  @override
  void initState() {
    super.initState();
    _search = TextEditingController();
    _filter = widget.initialFilter;
    _view = _prefs.libraryView;
    _sort = _prefs.librarySort;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _setSort(LibrarySort sort) {
    setState(() => _sort = sort);
    unawaited(_prefs.setLibrarySort(sort));
  }

  void _setView(LibraryView view) {
    setState(() => _view = view);
    unawaited(_prefs.setLibraryView(view));
  }

  void _clearSearch() {
    _search.clear();
    setState(() {});
  }

  void _open(Book book) {
    unawaited((widget.openBook ?? readEbook)(book));
  }

  void _import() {
    unawaited((widget.importBooks ?? showImportDialog)());
  }

  void _actions(Book book) {
    final Bookstore store = _store;
    unawaited(
      showBookActionsSheet(
        context,
        book: book,
        setFavorite: store.setFavorite,
        deleteBook: store.deleteBook,
      ),
    );
  }

  /// The books to show: the filter and the search applied, then the sort.
  List<Book> _visible(List<Book> all) {
    final String query = _search.text.trim().toLowerCase();
    final List<Book> shown = all.where((Book book) {
      if (_filter == LibraryFilter.favorites && book.isFavorite != 1) {
        return false;
      }
      if (query.isEmpty) return true;
      return book.title.toLowerCase().contains(query) ||
          displayAuthor(book.author).toLowerCase().contains(query);
    }).toList();
    shown.sort(_comparatorFor(_sort));
    return shown;
  }

  @override
  Widget build(BuildContext context) {
    final Bookstore store = _store;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Library'),
        actions: <Widget>[_SortMenu(selected: _sort, onSelected: _setSort)],
      ),
      body: SafeArea(
        child: Observer(
          builder: (BuildContext context) {
            // The list is worked out here, inside the Observer, so a store
            // change (a delete, a favourite, a new import) rebuilds it.
            final List<Book> all = store.books;
            final List<Book> visible = _visible(all);
            final bool failed = store.loadError != null;
            return CustomScrollView(
              slivers: <Widget>[
                ..._slivers(
                  context,
                  all,
                  visible,
                  loading: store.isLoading,
                  failed: failed,
                ),
              ],
            );
          },
        ),
      ),
      floatingActionButton: Observer(
        builder: (BuildContext context) {
          if (store.books.isEmpty) return const SizedBox.shrink();
          return FloatingActionButton(
            onPressed: _import,
            tooltip: 'Import',
            shape: const CircleBorder(),
            child: const Icon(Icons.add),
          );
        },
      ),
    );
  }

  List<Widget> _slivers(
    BuildContext context,
    List<Book> all,
    List<Book> visible, {
    required bool loading,
    required bool failed,
  }) {
    final Spacing space = context.space;
    final EdgeInsets sideMargins = EdgeInsets.symmetric(horizontal: space.md);

    if (all.isEmpty) {
      if (loading) {
        return <Widget>[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              space.md,
              space.xs,
              space.md,
              space.md,
            ),
            sliver: const SliverToBoxAdapter(child: _Skeleton()),
          ),
        ];
      }
      if (failed) {
        return <Widget>[
          _emptyState(
            heading: "Couldn't load your library",
            line: 'Something went wrong reading your books.',
            action: 'Try again',
            onAction: () => unawaited(_store.getBooks()),
          ),
        ];
      }
      return <Widget>[
        _emptyState(
          heading: 'Your library is empty',
          line: 'Import a book to start reading.',
          action: 'Import books',
          onAction: _import,
        ),
      ];
    }

    // Clears the Import button, whose height and margin are 56 and 16.
    final double fabClearance = space.xxl * 2;
    final String query = _search.text.trim();

    return <Widget>[
      SliverPadding(
        padding: EdgeInsets.fromLTRB(space.md, space.xs, space.md, 0),
        sliver: SliverToBoxAdapter(child: _searchBar(context)),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(space.md, space.sm, space.md, space.sm),
        sliver: SliverToBoxAdapter(child: _controls(context, visible.length)),
      ),
      if (visible.isEmpty)
        if (query.isNotEmpty)
          _emptyState(
            heading: 'No books match "$query"',
            line: 'Try another title or author.',
            action: 'Clear search',
            onAction: _clearSearch,
            bottomInset: fabClearance,
          )
        else
          _emptyState(
            heading: 'No favorites yet',
            line: "Open a book's menu and choose Favorite.",
            action: 'Show all books',
            onAction: () => setState(() => _filter = LibraryFilter.all),
            bottomInset: fabClearance,
          )
      else
        SliverPadding(
          padding: sideMargins.copyWith(bottom: fabClearance),
          sliver: _view == LibraryView.grid
              ? _grid(visible)
              : _list(visible, space),
        ),
    ];
  }

  Widget _searchBar(BuildContext context) {
    return SearchBar(
      controller: _search,
      focusNode: widget.searchFocusNode,
      hintText: 'Search title or author',
      leading: const Icon(Icons.search),
      trailing: <Widget>[
        if (_search.text.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Clear search',
            onPressed: _clearSearch,
          ),
      ],
      elevation: const WidgetStatePropertyAll<double>(0),
      onChanged: (String _) => setState(() {}),
    );
  }

  Widget _controls(BuildContext context, int shown) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    return Wrap(
      spacing: space.sm,
      runSpacing: space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        SegmentedButton<LibraryFilter>(
          segments: const <ButtonSegment<LibraryFilter>>[
            ButtonSegment<LibraryFilter>(
              value: LibraryFilter.all,
              label: Text('All'),
            ),
            ButtonSegment<LibraryFilter>(
              value: LibraryFilter.favorites,
              label: Text('Favorites'),
            ),
          ],
          selected: <LibraryFilter>{_filter},
          onSelectionChanged: (Set<LibraryFilter> next) {
            setState(() => _filter = next.first);
          },
        ),
        SegmentedButton<LibraryView>(
          showSelectedIcon: false,
          segments: const <ButtonSegment<LibraryView>>[
            ButtonSegment<LibraryView>(
              value: LibraryView.grid,
              icon: Icon(Icons.grid_view),
              tooltip: 'Grid',
            ),
            ButtonSegment<LibraryView>(
              value: LibraryView.list,
              icon: Icon(Icons.view_list),
              tooltip: 'List',
            ),
          ],
          selected: <LibraryView>{_view},
          onSelectionChanged: (Set<LibraryView> next) => _setView(next.first),
        ),
        Text(
          shown == 1 ? '1 book' : '$shown books',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _grid(List<Book> books) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final double gap = context.space.md;
        final ({int columns, double cellWidth}) geometry = _gridGeometry(
          constraints.crossAxisExtent,
          gap,
        );
        return SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: geometry.columns,
            mainAxisExtent: BookCard.gridExtent(context, geometry.cellWidth),
            crossAxisSpacing: gap,
            mainAxisSpacing: gap,
          ),
          delegate: SliverChildBuilderDelegate((BuildContext context, int i) {
            final Book book = books[i];
            return BookCard(
              key: ValueKey<String>(book.id),
              book: book,
              onOpen: () => _open(book),
              onActions: () => _actions(book),
            );
          }, childCount: books.length),
        );
      },
    );
  }

  Widget _list(List<Book> books, Spacing space) {
    return SliverList.separated(
      itemCount: books.length,
      itemBuilder: (BuildContext context, int i) {
        final Book book = books[i];
        return BookCard(
          key: ValueKey<String>(book.id),
          book: book,
          layout: BookCardLayout.list,
          onOpen: () => _open(book),
          onActions: () => _actions(book),
        );
      },
      separatorBuilder: (BuildContext context, int i) =>
          SizedBox(height: space.xs),
    );
  }

  Widget _emptyState({
    required String heading,
    required String line,
    required String action,
    required VoidCallback onAction,
    double bottomInset = 0,
  }) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: _EmptyState(
          heading: heading,
          line: line,
          action: action,
          onAction: onAction,
        ),
      ),
    );
  }
}

/// Columns and cell width for a grid [extent] wide with [gap] between cells.
/// Always at least two columns.
({int columns, double cellWidth}) _gridGeometry(double extent, double gap) {
  final int columns = math.max(
    2,
    ((extent + gap) / (_gridCellTarget + gap)).floor(),
  );
  return (
    columns: columns,
    cellWidth: (extent - (columns - 1) * gap) / columns,
  );
}

/// The sort menu: an icon button that opens one item per order, with a check
/// on the current one.
class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.selected, required this.onSelected});

  final LibrarySort selected;
  final ValueChanged<LibrarySort> onSelected;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      builder:
          (BuildContext context, MenuController controller, Widget? child) {
            return IconButton(
              icon: const Icon(Icons.sort),
              tooltip: 'Sort',
              onPressed: () {
                if (controller.isOpen) {
                  controller.close();
                } else {
                  controller.open();
                }
              },
            );
          },
      menuChildren: <Widget>[
        for (final LibrarySort sort in LibrarySort.values)
          MenuItemButton(
            leadingIcon: sort == selected
                ? const Icon(Icons.check)
                : const SizedBox.square(dimension: 24),
            onPressed: () => onSelected(sort),
            child: Text(_sortLabel(sort)),
          ),
      ],
    );
  }
}

String _sortLabel(LibrarySort sort) {
  return switch (sort) {
    LibrarySort.titleAsc => 'Title A–Z',
    LibrarySort.titleDesc => 'Title Z–A',
    LibrarySort.recentlyAdded => 'Recently added',
    LibrarySort.recentlyRead => 'Recently read',
    LibrarySort.author => 'Author',
  };
}

int _byTitle(Book a, Book b) {
  final int byName = a.title.toLowerCase().compareTo(b.title.toLowerCase());
  return byName != 0 ? byName : a.id.compareTo(b.id);
}

/// True when [raw] is one of the values `displayAuthor` reads as no author.
bool _authorMissing(String raw) => displayAuthor(raw) == displayAuthor(null);

/// The order for [sort]. Every order breaks ties by title.
Comparator<Book> _comparatorFor(LibrarySort sort) {
  return switch (sort) {
    LibrarySort.titleAsc => _byTitle,
    LibrarySort.titleDesc => (Book a, Book b) => _byTitle(b, a),
    LibrarySort.recentlyAdded => (Book a, Book b) {
      final int byDate = b.addedDate.compareTo(a.addedDate);
      return byDate != 0 ? byDate : _byTitle(a, b);
    },
    LibrarySort.recentlyRead => (Book a, Book b) {
      final DateTime? readA = a.lastRead;
      final DateTime? readB = b.lastRead;
      if (readA == null && readB == null) return _byTitle(a, b);
      if (readA == null) return 1;
      if (readB == null) return -1;
      final int byDate = readB.compareTo(readA);
      return byDate != 0 ? byDate : _byTitle(a, b);
    },
    LibrarySort.author => (Book a, Book b) {
      final bool missingA = _authorMissing(a.author);
      final bool missingB = _authorMissing(b.author);
      if (missingA != missingB) return missingA ? 1 : -1;
      if (missingA) return _byTitle(a, b);
      final int byAuthor = displayAuthor(a.author)
          .toLowerCase()
          .compareTo(displayAuthor(b.author).toLowerCase());
      return byAuthor != 0 ? byAuthor : _byTitle(a, b);
    },
  };
}

/// Static boxes where the books will be, on the cards' own grid.
class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final double gap = context.space.md;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final ({int columns, double cellWidth}) geometry = _gridGeometry(
          constraints.maxWidth,
          gap,
        );
        final double height = BookCard.gridExtent(context, geometry.cellWidth);
        return Semantics(
          label: 'Loading books',
          child: ExcludeSemantics(
            child: Wrap(
              spacing: gap,
              runSpacing: gap,
              children: <Widget>[
                for (int i = 0; i < _skeletonCount; i++)
                  SizedBox(
                    width: geometry.cellWidth,
                    height: height,
                    child: DecoratedBox(
                      key: const ValueKey<String>('library-skeleton-tile'),
                      decoration: ShapeDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        shape:
                            theme.cardTheme.shape ??
                            const RoundedRectangleBorder(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A heading, one line and one action, centred.
class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.heading,
    required this.line,
    required this.action,
    required this.onAction,
  });

  final String heading;
  final String line;
  final String action;
  final VoidCallback onAction;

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
              heading,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
            SizedBox(height: space.xxs),
            Text(
              line,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            SizedBox(height: space.md),
            FilledButton(onPressed: onAction, child: Text(action)),
          ],
        ),
      ),
    );
  }
}
