import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The reader's top bar (back, title, slots, overflow) and bottom bar (chapter
/// title and percentage).
///
/// It overlays the text and is meant to sit in a [Stack] over the renderer, so
/// showing or hiding it never changes the renderer's size. Each bar sits inside
/// the live [MediaQuery.viewPaddingOf], so the system bars, which return over
/// the content while the chrome shows, never cover a control. A hidden chrome
/// takes no taps and builds nothing once its animation ends.
class ReaderChrome extends StatefulWidget {
  const ReaderChrome({
    super.key,
    required this.visible,
    required this.title,
    required this.progress,
    required this.extraActions,
    this.contentsBuilder,
    this.bookmarkBuilder,
    this.onSettings,
  });

  final bool visible;
  final String title;

  /// The latest position, for the footer. Null before the first one.
  final ReaderProgress? progress;

  /// The adapter's overflow-menu entries. The menu is absent when empty.
  final List<ReaderAction> extraActions;

  /// The Contents control, built when not null and omitted when null.
  final WidgetBuilder? contentsBuilder;

  /// The bookmark control, built when not null and omitted when null.
  final WidgetBuilder? bookmarkBuilder;

  /// Opens the reading settings. The top bar shows its button when this is not
  /// null.
  final VoidCallback? onSettings;

  @override
  State<ReaderChrome> createState() => _ReaderChromeState();
}

class _ReaderChromeState extends State<ReaderChrome>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 180);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
    value: widget.visible ? 1 : 0,
  );

  @override
  void didUpdateWidget(ReaderChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (widget.visible) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (BuildContext context, Widget? _) {
        if (_controller.isDismissed) return const SizedBox.shrink();
        final EdgeInsets inset = MediaQuery.viewPaddingOf(context);
        return IgnorePointer(
          ignoring: !widget.visible,
          child: Stack(
            children: <Widget>[
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _Slide(
                  animation: _controller,
                  from: const Offset(0, -1),
                  child: _TopBar(
                    inset: inset,
                    title: widget.title,
                    extraActions: widget.extraActions,
                    contentsBuilder: widget.contentsBuilder,
                    bookmarkBuilder: widget.bookmarkBuilder,
                    onSettings: widget.onSettings,
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: _Slide(
                  animation: _controller,
                  from: const Offset(0, 1),
                  child: _BottomBar(inset: inset, progress: widget.progress),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Slides and fades [child] in from [from] as [animation] runs to 1.
class _Slide extends StatelessWidget {
  const _Slide({
    required this.animation,
    required this.from,
    required this.child,
  });

  final Animation<double> animation;
  final Offset from;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween<Offset>(begin: from, end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.inset,
    required this.title,
    required this.extraActions,
    required this.contentsBuilder,
    required this.bookmarkBuilder,
    required this.onSettings,
  });

  final EdgeInsets inset;
  final String title;
  final List<ReaderAction> extraActions;
  final WidgetBuilder? contentsBuilder;
  final WidgetBuilder? bookmarkBuilder;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;

    return Material(
      key: const Key('reader-top-bar'),
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: EdgeInsets.fromLTRB(inset.left, inset.top, inset.right, 0),
        child: SizedBox(
          height: kToolbarHeight,
          child: Row(
            children: <Widget>[
              IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.maybePop(context),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: space.xs),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              ?contentsBuilder?.call(context),
              ?bookmarkBuilder?.call(context),
              if (onSettings != null)
                IconButton(
                  tooltip: 'Reading settings',
                  icon: const Icon(Icons.text_format),
                  onPressed: onSettings,
                ),
              if (extraActions.isNotEmpty) _OverflowMenu(actions: extraActions),
            ],
          ),
        ),
      ),
    );
  }
}

class _OverflowMenu extends StatelessWidget {
  const _OverflowMenu({required this.actions});

  final List<ReaderAction> actions;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<ReaderAction>(
      tooltip: 'More',
      onSelected: (ReaderAction action) => action.onSelected(),
      itemBuilder: (BuildContext context) {
        return <PopupMenuEntry<ReaderAction>>[
          for (final ReaderAction action in actions)
            PopupMenuItem<ReaderAction>(
              value: action,
              child: Row(
                children: <Widget>[
                  if (action.icon != null) ...<Widget>[
                    Icon(action.icon),
                    SizedBox(width: context.space.sm),
                  ],
                  Text(action.label),
                ],
              ),
            ),
        ];
      },
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.inset, required this.progress});

  final EdgeInsets inset;
  final ReaderProgress? progress;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    final TextStyle? style = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final String? chapter = progress?.chapterTitle;
    final ReadingPosition? position = progress?.position;
    final double? total = position?.totalProgression;
    final int? page = position?.page;
    final int? pageCount = position?.pageCount;
    final String? pageLabel =
        position?.kind == ReadingPositionKind.page &&
            page != null &&
            pageCount != null
        ? 'Page $page of $pageCount'
        : null;

    return Material(
      key: const Key('reader-bottom-bar'),
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          inset.left + space.md,
          space.sm,
          inset.right + space.md,
          inset.bottom + space.sm,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: chapter == null
                  ? const SizedBox.shrink()
                  : Text(
                      chapter,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
            ),
            if (pageLabel != null) ...<Widget>[
              SizedBox(width: space.md),
              Flexible(
                child: Text(
                  pageLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ],
            if (total != null) ...<Widget>[
              SizedBox(width: space.md),
              Text('${(total * 100).round()}%', style: style),
            ],
          ],
        ),
      ),
    );
  }
}
