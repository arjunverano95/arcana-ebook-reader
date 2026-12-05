import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/util/navigation.dart';

import 'stores/bookstore.dart';

BuildEnvironment get env => _env!;

/// The environment, or null before [BuildEnvironment.init] has run, as in
/// widget tests.
BuildEnvironment? get envOrNull => _env;
BuildEnvironment? _env;

class BuildEnvironment {
  /// The backend server.
  final Bookstore bookstore;
  final Navigation navigation;

  /// The user's saved choices, loaded once at startup.
  final AppPrefs prefs;

  BuildEnvironment._init({
    required this.bookstore,
    required this.navigation,
    required this.prefs,
  });

  /// Sets up the top-level [env] getter on the first call only.
  static Future<void> init() async {
    // Load preferences alongside the database; this never throws.
    final Future<AppPrefs> prefsLoad = AppPrefs.load();

    // Initialize database
    await DatabaseService.initialize();

    //Get env Config
    final BuildEnvironment environment = BuildEnvironment._init(
      bookstore: Bookstore(),
      navigation: Navigation(),
      prefs: await prefsLoad,
    );
    _env = environment;
    await environment.bookstore.getBooks();
  }
}
