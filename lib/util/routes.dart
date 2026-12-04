import 'package:arcana_ebook_reader/screens/favorites.dart';
import 'package:arcana_ebook_reader/screens/home.dart';
import 'package:arcana_ebook_reader/screens/library.dart';
import 'package:material_ui/material_ui.dart';

Route<dynamic> generateRoute(RouteSettings settings) {
  switch (settings.name) {
    case 'home':
      return MaterialPageRoute(
        settings: settings,
        builder: (context) => const Home(),
      );

    case 'favorites':
      return MaterialPageRoute(
        settings: settings,
        builder: (context) => const FavoritesScreen(),
      );

    case 'library':
      final String? searchQuery = settings.arguments as String?;
      return MaterialPageRoute(
        settings: settings,
        builder: (context) => Library(initialSearchQuery: searchQuery),
      );
    default:
      return MaterialPageRoute(
        builder: (context) => const SafeArea(
          child: Scaffold(body: Center(child: Text('Error Loading Screen'))),
        ),
      );
  }
}
