import 'dart:async';

import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/import/open_with.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/util/routes.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:material_ui/material_ui.dart';

import 'screens/home.dart';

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
  runApp(const ArcanaEbookReader());
  unawaited(startOpenWith());
}

class ArcanaEbookReader extends StatelessWidget {
  const ArcanaEbookReader({
    super.key,
    this.home = const Home(),
    this.navigatorKey,
  });

  /// The first screen. Tests pass a probe in its place.
  final Widget home;

  /// Overrides the app navigator key; tests have no [env] to read it from.
  final GlobalKey<NavigatorState>? navigatorKey;

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return ScreenUtilInit(
      designSize: const Size(750, 1334),
      // allowFontScaling: true,
      builder: (context, child) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: navigatorKey ?? env.navigation.navigatorKey,
          title: 'Arcana Ebook Reader',
          onGenerateRoute: generateRoute,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: ThemeMode.system,
          // Home and Library put a SafeArea over the AppBar, so nothing
          // annotates the status bar; this region forwards the theme's style.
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
          home: child,
          // builder: EasyLoading.init(),
        );
      },
      child: home,
    );
  }
}
