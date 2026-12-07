import 'dart:async';

import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/extension.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/book_actions_sheet.dart';
import 'package:arcana_ebook_reader/widgets/book_card.dart';
import 'package:arcana_ebook_reader/widgets/ebookReader.dart';
import 'package:arcana_ebook_reader/widgets/importBooks.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:material_ui/material_ui.dart';

/// How many books Recently added lists.
const int _recentlyAddedCount = 5;

/// The first screen: the book the reader was last in, with a Resume button,
/// then the books added most recently.
///
/// The named parameters are seams for tests. Each defaults to the app's own.
class Home extends StatelessWidget {
  const Home({
    super.key,
    this.store,
    this.openBook,
    this.importBooks,
    this.onSearch,
  });

  final Bookstore? store;
  final Future<void> Function(Book book)? openBook;
  final Future<void> Function()? importBooks;

  /// Called by the Search button. Without it the button isn't shown.
  final VoidCallback? onSearch;

  Bookstore get _store => store ?? env.bookstore;

  void _open(Book book) {
    unawaited((openBook ?? readEbook)(book));
  }

  void _import() {
    unawaited((importBooks ?? showImportDialog)());
  }

  void _actions(BuildContext context, Book book) {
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

  /// The book with the latest `lastRead`, or null when none has been read.
  Book? _lastRead(List<Book> books) {
    final List<Book> read = books
        .where((Book book) => book.lastRead != null)
        .toList();
    if (read.isEmpty) return null;
    read.sort((Book a, Book b) => b.lastRead.compareToWithNull(a.lastRead));
    return read.first;
  }

  /// The newest [_recentlyAddedCount] books, newest first.
  List<Book> _recentlyAdded(List<Book> books) {
    final List<Book> sorted = List<Book>.of(books)
      ..sort((Book a, Book b) => b.addedDate.compareTo(a.addedDate));
    return sorted.take(_recentlyAddedCount).toList();
  }

  @override
  Widget build(BuildContext context) {
    final Bookstore store = _store;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Arcana'),
        actions: <Widget>[
          Observer(
            builder: (BuildContext context) {
              // Read first, so the Observer always watches the store.
              final bool hasBooks = store.books.isNotEmpty;
              if (onSearch == null || !hasBooks) {
                return const SizedBox.shrink();
              }
              return IconButton(
                icon: const Icon(Icons.search),
                tooltip: 'Search',
                onPressed: onSearch,
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Observer(
          builder: (BuildContext context) {
            // Read here, inside the Observer, so a store change rebuilds it.
            final List<Book> books = store.books;
            final bool loading = store.isLoading;
            final bool failed = store.loadError != null;
            return CustomScrollView(
              slivers: <Widget>[
                ..._slivers(
                  context,
                  books,
                  loading: loading,
                  failed: failed,
                  store: store,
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
            // Home and the Library can share a route, and two default hero
            // tags in one route crash a push.
            heroTag: null,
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
    List<Book> books, {
    required bool loading,
    required bool failed,
    required Bookstore store,
  }) {
    final Spacing space = context.space;

    if (books.isEmpty) {
      if (loading) {
        return <Widget>[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              space.md,
              space.xs,
              space.md,
              space.md,
            ),
            sliver: const SliverToBoxAdapter(child: _LoadingPlaceholder()),
          ),
        ];
      }
      if (failed) {
        return <Widget>[
          SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyState(
              heading: "Couldn't load your library",
              line: 'Something went wrong reading your books.',
              action: 'Try again',
              onAction: () => unawaited(store.getBooks()),
            ),
          ),
        ];
      }
      return <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: _EmptyState(
            heading: 'Your library is empty',
            line: 'Import a book to start reading.',
            action: 'Import books',
            onAction: _import,
          ),
        ),
      ];
    }

    final Book? lead = _lastRead(books);
    final List<Book> recent = _recentlyAdded(books);
    // Clears the Import button, whose height and margin are 56 and 16.
    final double fabClearance = space.xxl * 2;

    return <Widget>[
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          space.md,
          space.xs,
          space.md,
          fabClearance,
        ),
        sliver: SliverList.list(
          children: <Widget>[
            if (lead != null) ...<Widget>[
              const _Heading('Continue reading'),
              BookCard(
                book: lead,
                layout: BookCardLayout.list,
                emphasis: BookCardEmphasis.lead,
                onOpen: () => _open(lead),
                onActions: () => _actions(context, lead),
              ),
              SizedBox(height: space.sm),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _open(lead),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Resume'),
                ),
              ),
              SizedBox(height: space.lg),
            ],
            const _Heading('Recently added'),
            for (int i = 0; i < recent.length; i++) ...<Widget>[
              if (i > 0) SizedBox(height: space.xs),
              BookCard(
                key: ValueKey<String>('recent-${recent[i].id}'),
                book: recent[i],
                layout: BookCardLayout.list,
                onOpen: () => _open(recent[i]),
                onActions: () => _actions(context, recent[i]),
              ),
            ],
          ],
        ),
      ),
    ];
  }
}

/// A section heading.
class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    return Semantics(
      header: true,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: space.xs),
        child: Text(
          text,
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// A still box where the lead card will be. It doesn't animate.
class _LoadingPlaceholder extends StatelessWidget {
  const _LoadingPlaceholder();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    return Semantics(
      label: 'Loading your books',
      child: ExcludeSemantics(
        child: SizedBox(
          key: const ValueKey<String>('home-loading-placeholder'),
          height: space.xxl * 2,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              shape: theme.cardTheme.shape ?? const RoundedRectangleBorder(),
            ),
          ),
        ),
      ),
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
