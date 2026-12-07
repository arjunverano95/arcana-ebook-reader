import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/screens/home.dart';
import 'package:arcana_ebook_reader/screens/library.dart';
import 'package:arcana_ebook_reader/screens/settings.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:material_ui/material_ui.dart';

/// The app's first screen: Home, Library and Settings under a bottom
/// navigation bar.
///
/// Every tab stays built while another shows, so each keeps its scroll and its
/// search text. Back on Library or Settings returns to Home; back on Home
/// leaves the app.
///
/// The named parameters are seams for tests, passed down to the tabs. Each
/// defaults to the app's own.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.store,
    this.prefs,
    this.openBook,
    this.importBooks,
  });

  final Bookstore? store;
  final AppPrefs? prefs;
  final Future<void> Function(Book book)? openBook;
  final Future<void> Function()? importBooks;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const int _homeIndex = 0;
  static const int _libraryIndex = 1;

  final FocusNode _searchFocus = FocusNode(debugLabel: 'Library search');
  int _index = _homeIndex;

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  /// Shows Library and focuses its search field. A hidden tab can't take
  /// focus, so the request waits for the frame that shows Library.
  void _openSearch() {
    setState(() => _index = _libraryIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _index == _homeIndex,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) setState(() => _index = _homeIndex);
      },
      child: Scaffold(
        // Each tab has its own messenger, so a SnackBar lands in that tab's
        // Scaffold and moves that tab's button up, not under it.
        body: IndexedStack(
          index: _index,
          children: <Widget>[
            ScaffoldMessenger(
              child: Home(
                store: widget.store,
                openBook: widget.openBook,
                importBooks: widget.importBooks,
                onSearch: _openSearch,
              ),
            ),
            ScaffoldMessenger(
              child: Library(
                store: widget.store,
                prefs: widget.prefs,
                openBook: widget.openBook,
                importBooks: widget.importBooks,
                searchFocusNode: _searchFocus,
              ),
            ),
            ScaffoldMessenger(child: SettingsScreen(prefs: widget.prefs)),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          onDestinationSelected: (int index) => setState(() => _index = index),
          destinations: const <NavigationDestination>[
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.local_library_outlined),
              selectedIcon: Icon(Icons.local_library),
              label: 'Library',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}
