import 'package:flutter_screenutil/flutter_screenutil.dart';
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

class _FullScreenLoader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(color: Color.fromRGBO(0, 0, 0, 0.2)),
      child: Center(
        child: Container(
          padding: EdgeInsets.all(5.sp),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.all(Radius.circular(5.sp)),
          ),
          child: Image.asset(
            'assets/images/arcana_ebook_reader.png',
            fit: BoxFit.contain,
            width: 80.sp,
            height: 80.sp,
          ),
        ),
      ),
    );
  }
}
