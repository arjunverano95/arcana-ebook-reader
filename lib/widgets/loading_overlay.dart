import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

class LoadingOverlay {
  BuildContext _context;
  DialogRoute<void>? _route;

  void hide() {
    final route = _route;
    _route = null;
    if (route == null) return;
    final navigator = route.navigator;
    if (navigator != null && route.isActive) {
      navigator.removeRoute(route);
    }
  }

  void show() {
    if (_route != null) return;
    final navigator = Navigator.of(_context, rootNavigator: true);
    final theme = Theme.of(_context);
    final route = DialogRoute<void>(
      context: _context,
      builder: (_) => _FullScreenLoader(),
      barrierDismissible: false,
      barrierColor:
          DialogTheme.of(_context).barrierColor ??
          theme.dialogTheme.barrierColor ??
          (theme.useMaterial3
              ? theme.colorScheme.scrim.withValues(alpha: 0.32)
              : Colors.black54),
      useSafeArea: true,
      themes: InheritedTheme.capture(from: _context, to: navigator.context),
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    );
    _route = route;
    navigator.push(route);
  }

  Future<T> during<T>(Future<T> future) {
    show();
    return future.whenComplete(() => hide());
  }

  LoadingOverlay._create(this._context);

  factory LoadingOverlay.of(BuildContext context) {
    return LoadingOverlay._create(context);
  }
}

/// A centred card holding the progress indicator. The route's own barrier is
/// the scrim, so this paints no layer of its own behind the card.
class _FullScreenLoader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final Spacing space = context.space;
    return Center(
      // The card's corners come from the theme's card shape.
      child: Card(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        child: Padding(
          padding: EdgeInsets.all(space.lg),
          child: const CircularProgressIndicator(semanticsLabel: 'Loading'),
        ),
      ),
    );
  }
}
