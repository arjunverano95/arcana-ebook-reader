import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

enum _BookAction { favorite, delete }

/// Opens the actions for [book] in a bottom sheet: Favorite (or Unfavorite)
/// and Delete.
///
/// Delete asks first, because it removes the book's file as well. The caller
/// passes the store's actions, so the sheet reads no app state. A failed
/// action says so in a snackbar.
Future<void> showBookActionsSheet(
  BuildContext context, {
  required Book book,
  required Future<DbResult<void>> Function(String id, bool favorite)
  setFavorite,
  required Future<DbResult<void>> Function(String id) deleteBook,
}) async {
  // Taken now: after a delete the list drops the card that opened this, so its
  // context is gone by the time a failure needs to be shown.
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);

  final _BookAction? action = await showModalBottomSheet<_BookAction>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (BuildContext sheetContext) => _ActionsSheet(book: book),
  );
  if (action == null) return;

  switch (action) {
    case _BookAction.favorite:
      final DbResult<void> result = await setFavorite(
        book.id,
        book.isFavorite != 1,
      );
      if (result is DbFailure<void>) {
        _say(messenger, "Couldn't update the book.");
      }
    case _BookAction.delete:
      if (!context.mounted) return;
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (BuildContext dialogContext) => _ConfirmDelete(book: book),
      );
      if (confirmed != true) return;
      final DbResult<void> result = await deleteBook(book.id);
      if (result is DbFailure<void>) {
        _say(messenger, "Couldn't delete the book.");
      }
  }
}

void _say(ScaffoldMessengerState? messenger, String message) {
  if (messenger == null || !messenger.mounted) return;
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

class _ActionsSheet extends StatelessWidget {
  const _ActionsSheet({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    final bool favorite = book.isFavorite == 1;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.symmetric(horizontal: space.md),
            child: Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          SizedBox(height: space.xs),
          ListTile(
            leading: Icon(favorite ? Icons.favorite : Icons.favorite_border),
            title: Text(favorite ? 'Unfavorite' : 'Favorite'),
            onTap: () => Navigator.of(context).pop(_BookAction.favorite),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Delete'),
            onTap: () => Navigator.of(context).pop(_BookAction.delete),
          ),
          SizedBox(height: space.xs),
        ],
      ),
    );
  }
}

class _ConfirmDelete extends StatelessWidget {
  const _ConfirmDelete({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return AlertDialog(
      // At a large text size the title and message scroll rather than clip.
      scrollable: true,
      title: Text('Delete "${book.title}"?'),
      content: const Text(
        'This removes the book and its file from this device.',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}
