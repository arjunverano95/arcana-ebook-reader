import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/book_cover.dart';
import 'package:material_ui/material_ui.dart';

const String _unknownAuthor = 'Unknown author';

/// The author to show for [author].
///
/// A missing author is null, empty, only whitespace, or either spelling the
/// importers have stored ("Unknown Author", "Unknown author"). All of those
/// read "Unknown author". Any other value is shown as stored.
String displayAuthor(String? author) {
  if (author == null ||
      author.trim().isEmpty ||
      author == 'Unknown Author' ||
      author == _unknownAuthor) {
    return _unknownAuthor;
  }
  return author;
}

/// How a [BookCard] is laid out.
enum BookCardLayout {
  /// A cover over its title, in a grid cell of bounded width and height.
  grid,

  /// A row: a small cover, the text, and the actions button.
  list,
}

/// How much weight a [BookCard] carries among its peers.
enum BookCardEmphasis {
  standard,

  /// The one card a group leads with: its title is one type step up and its
  /// surface one step up.
  lead,
}

/// A book as a card, for the Library's grid and list and for Home.
///
/// Tapping opens the book. With [onActions] there's a long press in the grid
/// and a "Book actions" button in the list; without it, neither.
class BookCard extends StatelessWidget {
  const BookCard({
    super.key,
    required this.book,
    this.layout = BookCardLayout.grid,
    this.emphasis = BookCardEmphasis.standard,
    required this.onOpen,
    this.onActions,
  });

  final Book book;
  final BookCardLayout layout;
  final BookCardEmphasis emphasis;
  final VoidCallback onOpen;
  final VoidCallback? onActions;

  /// The height a grid cell needs for a card [cellWidth] wide: the 2:3 cover,
  /// then two title lines, an author line and the progress row, at the text
  /// scale in [context]. The Library uses it as the grid's `mainAxisExtent`,
  /// so a cell grows with the text instead of overflowing.
  static double gridExtent(
    BuildContext context,
    double cellWidth, {
    BookCardEmphasis emphasis = BookCardEmphasis.standard,
  }) {
    final TextTheme text = Theme.of(context).textTheme;
    final Spacing space = context.space;
    final double title = _lineHeight(context, _titleStyle(text, emphasis));
    final double author = _lineHeight(context, text.bodyMedium);
    final double progress = _lineHeight(context, text.bodyMedium);
    final double details =
        2 * space.sm + 2 * title + space.xxs + author + space.xxs + progress;
    // Round up, so the cell is never a hair short of what the card lays out.
    return (cellWidth / _coverRatio + details).ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool lead = emphasis == BookCardEmphasis.lead;
    return Card(
      color: lead ? theme.colorScheme.surfaceContainerHigh : null,
      clipBehavior: Clip.antiAlias,
      child: switch (layout) {
        BookCardLayout.grid => _GridBody(card: this),
        BookCardLayout.list => _ListBody(card: this),
      },
    );
  }
}

const double _coverRatio = 2 / 3;

TextStyle? _titleStyle(TextTheme text, BookCardEmphasis emphasis) {
  return emphasis == BookCardEmphasis.lead ? text.titleLarge : text.titleMedium;
}

double _lineHeight(BuildContext context, TextStyle? style) {
  final TextPainter painter = TextPainter(
    text: TextSpan(text: 'A', style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final double height = painter.height;
  painter.dispose();
  return height;
}

/// The book's progress as a whole percentage, or null for a book that hasn't
/// been started.
int? _startedPercent(Book book) {
  final double? progress = book.progressPercent;
  if (progress == null || progress <= 0) return null;
  return (progress * 100).round().clamp(0, 100);
}

String _openLabel(Book book) {
  final int percent = ((book.progressPercent ?? 0) * 100).round().clamp(0, 100);
  return '${book.title} by ${displayAuthor(book.author)}, $percent% read';
}

/// The tappable, labelled open target. The visual texts under it are excluded
/// from semantics, so the label is the only thing read.
class _OpenTarget extends StatelessWidget {
  const _OpenTarget({required this.card, required this.child});

  final BookCard card;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final VoidCallback? longPress = card.layout == BookCardLayout.grid
        ? card.onActions
        : null;
    // The ink sits over the content in a transparent Material, so the cover
    // doesn't hide the ripple.
    return Semantics(
      container: true,
      label: _openLabel(card.book),
      button: true,
      onLongPressHint: longPress == null ? null : 'Book actions',
      child: Stack(
        children: <Widget>[
          child,
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: card.onOpen, onLongPress: longPress),
            ),
          ),
        ],
      ),
    );
  }
}

class _GridBody extends StatelessWidget {
  const _GridBody({required this.card});

  final BookCard card;

  @override
  Widget build(BuildContext context) {
    final Spacing space = context.space;
    return _OpenTarget(
      card: card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ExcludeSemantics(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                return BookCover(book: card.book, width: constraints.maxWidth);
              },
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(space.sm),
              child: _Details(card: card),
            ),
          ),
        ],
      ),
    );
  }
}

class _ListBody extends StatelessWidget {
  const _ListBody({required this.card});

  final BookCard card;

  @override
  Widget build(BuildContext context) {
    final Spacing space = context.space;
    final ColorScheme colors = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: space.xxl),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: _OpenTarget(
              card: card,
              child: Padding(
                padding: EdgeInsets.all(space.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    ExcludeSemantics(
                      child: SizedBox(
                        width: space.xxl,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(space.xs),
                          child: BookCover(book: card.book, width: space.xxl),
                        ),
                      ),
                    ),
                    SizedBox(width: space.sm),
                    Expanded(child: _Details(card: card)),
                  ],
                ),
              ),
            ),
          ),
          if (card.onActions != null) ...<Widget>[
            SizedBox(width: space.xs),
            IconButton(
              icon: const Icon(Icons.more_vert),
              tooltip: 'Book actions',
              color: colors.onSurfaceVariant,
              onPressed: card.onActions,
            ),
            SizedBox(width: space.xs),
          ],
        ],
      ),
    );
  }
}

/// The title, the author and, for a started book, the progress row.
class _Details extends StatelessWidget {
  const _Details({required this.card});

  final BookCard card;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Spacing space = context.space;
    final Book book = card.book;
    final int? percent = _startedPercent(book);
    final TextStyle? secondary = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );

    return ExcludeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            book.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _titleStyle(
              theme.textTheme,
              card.emphasis,
            )?.copyWith(color: colors.onSurface),
          ),
          SizedBox(height: space.xxs),
          Text(
            displayAuthor(book.author),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: secondary,
          ),
          if (percent != null) ...<Widget>[
            SizedBox(height: space.xxs),
            Row(
              children: <Widget>[
                Expanded(
                  child: LinearProgressIndicator(
                    value: book.progressPercent!.clamp(0.0, 1.0),
                  ),
                ),
                SizedBox(width: space.xs),
                Text('$percent%', style: secondary),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
