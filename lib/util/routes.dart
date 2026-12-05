import 'package:arcana_ebook_reader/screens/app_shell.dart';
import 'package:material_ui/material_ui.dart';

Route<dynamic> generateRoute(RouteSettings settings) {
  switch (settings.name) {
    case 'home':
      return MaterialPageRoute(
        settings: settings,
        builder: (context) => const AppShell(),
      );

    default:
      return MaterialPageRoute(
        builder: (context) => const SafeArea(
          child: Scaffold(body: Center(child: Text('Error Loading Screen'))),
        ),
      );
  }
}
