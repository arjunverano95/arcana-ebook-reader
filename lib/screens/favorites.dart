import 'package:arcana_ebook_reader/screens/library.dart';
import 'package:material_ui/material_ui.dart';

/// Favorites is the Library with its Favorites filter on.
class FavoritesScreen extends StatelessWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Library(initialFilter: LibraryFilter.favorites);
  }
}
