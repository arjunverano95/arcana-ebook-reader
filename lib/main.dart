import 'dart:async';

import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/import/open_with.dart';
import 'package:arcana_ebook_reader/screens/app_shell.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/util/routes.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:material_ui/material_ui.dart';

// import 'package:flutter/services.dart';

//void main() => runApp(Login());

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // SystemChrome.setEnabledSystemUIOverlays([]);
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  await BuildEnvironment.init();
  // Set before the first frame, so its status bar icons already match the
  // theme the saved mode resolves to.
  SystemChrome.setSystemUIOverlayStyle(
    initialOverlayStyle(
      env.prefs.themeMode,
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    ),
  );
  runApp(ArcanaEbookReader(themeMode: env.prefs.themeModeListenable));
  unawaited(startOpenWith());
}

/// The status bar style for the first frame: the style the app's own AppBar
/// and root region use for the brightness [mode] resolves to. [mode] system
/// follows [platformBrightness].
SystemUiOverlayStyle initialOverlayStyle(
  ThemeMode mode,
  Brightness platformBrightness,
) {
  final Brightness resolved = switch (mode) {
    ThemeMode.system => platformBrightness,
    ThemeMode.light => Brightness.light,
    ThemeMode.dark => Brightness.dark,
  };
  return buildTheme(resolved).appBarTheme.systemOverlayStyle!;
}

class ArcanaEbookReader extends StatelessWidget {
  const ArcanaEbookReader({
    super.key,
    this.home = const AppShell(),
    this.navigatorKey,
    this.themeMode,
  });

  /// The first screen. Tests pass a probe in its place.
  final Widget home;

  /// Overrides the app navigator key; tests have no [env] to read it from.
  final GlobalKey<NavigatorState>? navigatorKey;

  /// The saved appearance. A change applies at once. Null means
  /// [ThemeMode.system].
  final ValueListenable<ThemeMode>? themeMode;

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return ScreenUtilInit(
      designSize: const Size(750, 1334),
      // allowFontScaling: true,
      builder: (context, child) {
        final ValueListenable<ThemeMode>? mode = themeMode;
        if (mode == null) return _app(child, ThemeMode.system);
        return ValueListenableBuilder<ThemeMode>(
          valueListenable: mode,
          builder: (BuildContext context, ThemeMode value, Widget? _) =>
              _app(child, value),
        );
      },
      child: home,
    );
  }

  Widget _app(Widget? home, ThemeMode mode) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey ?? env.navigation.navigatorKey,
      title: 'Arcana Ebook Reader',
      onGenerateRoute: generateRoute,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: mode,
      // The screens' AppBars sit under a SafeArea or inside the shell, so
      // nothing reliably annotates the status bar; this region forwards the
      // theme's style.
      builder: (BuildContext context, Widget? navigator) {
        final ThemeData theme = Theme.of(context);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: theme.appBarTheme.systemOverlayStyle!,
          child: ColoredBox(
            color: theme.colorScheme.surface,
            child: navigator ?? const SizedBox.shrink(),
          ),
        );
      },
      home: home,
      // builder: EasyLoading.init(),
    );
  }
}
