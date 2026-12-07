import 'dart:convert';

import 'package:arcana_ebook_reader/util/log.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How the Library lays its books out.
enum LibraryView { grid, list }

/// The order the Library lists its books in.
enum LibrarySort { titleAsc, titleDesc, recentlyAdded, recentlyRead, author }

/// The user's saved choices, held in memory and written through to
/// `shared_preferences`.
///
/// Load it once with [load]. When storage is unavailable it still works, and
/// keeps its values for the session only.
class AppPrefs {
  AppPrefs._(
    this._store,
    this._libraryView,
    this._librarySort,
    ThemeMode themeMode,
    this._readerSettings,
  ) : _themeMode = ValueNotifier<ThemeMode>(themeMode);

  static const String _tag = 'AppPrefs';

  /// The key the Library's view choice is stored under.
  static const String libraryViewKey = 'library.view';

  /// The key the Library's sort choice is stored under.
  static const String librarySortKey = 'library.sort';

  /// The key the app's theme mode is stored under.
  static const String themeModeKey = 'appearance.theme';

  /// The key the reader's settings are stored under, as a JSON map.
  static const String readerSettingsKey = 'reader.settings';

  /// Every key this class may read or write. Add a new key here too.
  static const Set<String> _allowList = {
    libraryViewKey,
    librarySortKey,
    themeModeKey,
    readerSettingsKey,
  };

  /// The stored values, or null when storage could not be opened.
  final SharedPreferencesWithCache? _store;

  LibraryView _libraryView;
  LibrarySort _librarySort;
  final ValueNotifier<ThemeMode> _themeMode;
  Map<String, Object?>? _readerSettings;

  /// Opens the stored preferences. Never throws: when storage fails it logs
  /// the error and returns defaults that live in memory only.
  static Future<AppPrefs> load() async {
    try {
      final SharedPreferencesWithCache store =
          await SharedPreferencesWithCache.create(
            cacheOptions: SharedPreferencesWithCacheOptions(
              allowList: _allowList,
            ),
          );
      return AppPrefs._(
        store,
        _read(store, libraryViewKey, LibraryView.values, LibraryView.grid),
        _read(store, librarySortKey, LibrarySort.values, LibrarySort.titleAsc),
        _read(store, themeModeKey, ThemeMode.values, ThemeMode.system),
        _readJson(store, readerSettingsKey),
      );
    } catch (error, stack) {
      logError(_tag, error, stack);
      return AppPrefs._(
        null,
        LibraryView.grid,
        LibrarySort.titleAsc,
        ThemeMode.system,
        null,
      );
    }
  }

  /// The JSON map stored under [key], or null when none is stored or the
  /// stored value is not a JSON map.
  static Map<String, Object?>? _readJson(
    SharedPreferencesWithCache store,
    String key,
  ) {
    final Object? raw = store.get(key);
    if (raw is! String) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } catch (error, stack) {
      logError(_tag, error, stack);
    }
    return null;
  }

  /// The enum value stored under [key], or [fallback] when none is stored or
  /// the stored value is not one of [values].
  static T _read<T extends Enum>(
    SharedPreferencesWithCache store,
    String key,
    List<T> values,
    T fallback,
  ) {
    final Object? raw = store.get(key);
    if (raw is! String) return fallback;
    for (final T value in values) {
      if (value.name == raw) return value;
    }
    return fallback;
  }

  /// The Library's layout. Grid until the user picks the list.
  LibraryView get libraryView => _libraryView;

  /// The Library's sort order. Title A to Z until the user picks another.
  LibrarySort get librarySort => _librarySort;

  /// How the app picks light or dark. Follows the system until the user picks.
  ThemeMode get themeMode => _themeMode.value;

  /// Changes whenever [themeMode] does, so the app can follow it.
  ValueListenable<ThemeMode> get themeModeListenable => _themeMode;

  /// The reader's saved settings as a JSON map, or null when none are saved.
  Map<String, Object?>? get readerSettings => _readerSettings;

  /// Saves the Library's layout. The new value is kept for the session even
  /// when the write fails.
  Future<void> setLibraryView(LibraryView value) {
    _libraryView = value;
    return _write(libraryViewKey, value.name);
  }

  /// Saves the Library's sort order. The new value is kept for the session
  /// even when the write fails.
  Future<void> setLibrarySort(LibrarySort value) {
    _librarySort = value;
    return _write(librarySortKey, value.name);
  }

  /// Saves the theme mode. The new value is kept for the session even when
  /// the write fails.
  Future<void> setThemeMode(ThemeMode value) {
    _themeMode.value = value;
    return _write(themeModeKey, value.name);
  }

  /// Saves the reader's settings. The new value is kept for the session even
  /// when the write fails.
  Future<void> setReaderSettings(Map<String, Object?> value) {
    _readerSettings = value;
    return _write(readerSettingsKey, jsonEncode(value));
  }

  Future<void> _write(String key, String value) async {
    try {
      await _store?.setString(key, value);
    } catch (error, stack) {
      logError(_tag, error, stack);
    }
  }
}
