import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The screen for a book that can't be opened: the book's title, one plain
/// line about what went wrong, Back, and a quiet "Remove from library".
///
/// It doesn't pop or refresh anything itself. The caller's [onBack] and
/// [onRemove] do that. [onRemove] runs only after the reader confirms in the
/// dialog, so nothing is deleted without a second tap.
class ErrorView extends StatelessWidget {
  const ErrorView({
    super.key,
    required this.title,
    required this.message,
    required this.onBack,
    this.onRemove,
  });

  /// The book's title.
  final String title;

  /// The plain line about what went wrong.
  final String message;

  final VoidCallback onBack;

  /// Removes the book from the library. The "Remove from library" button is
  /// shown only when this isn't null.
  final Future<void> Function()? onRemove;

  Future<void> _confirmRemove(BuildContext context) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text('Remove "$title"?'),
          content: const Text("It's removed from your library."),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) await onRemove?.call();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final TextTheme text = theme.textTheme;
    final Spacing space = context.space;

    return Scaffold(
      appBar: AppBar(leading: BackButton(onPressed: onBack)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(space.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  title,
                  style: text.titleMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                SizedBox(height: space.xs),
                Text(
                  message,
                  style: text.headlineSmall?.copyWith(color: colors.onSurface),
                ),
                SizedBox(height: space.xl),
                FilledButton(onPressed: onBack, child: const Text('Back')),
                if (onRemove != null) ...<Widget>[
                  SizedBox(height: space.xs),
                  TextButton(
                    onPressed: () => _confirmRemove(context),
                    child: const Text('Remove from library'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
