import 'dart:convert';

import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// An in-memory store whose reads or writes can be made to fail.
base class _FailingPlatform extends InMemorySharedPreferencesAsync {
  _FailingPlatform({this.failReads = false, this.failWrites = false})
    : super.empty();

  final bool failReads;
  final bool failWrites;

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) {
    if (failReads) throw StateError('read failed');
    return super.getPreferences(parameters, options);
  }

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) {
    if (failWrites) throw StateError('write failed');
    return super.setString(key, value, options);
  }
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('an empty store gives grid and Title A to Z', () async {
    final AppPrefs prefs = await AppPrefs.load();

    expect(prefs.libraryView, LibraryView.grid);
    expect(prefs.librarySort, LibrarySort.titleAsc);
  });

  test('saved choices come back from a fresh load', () async {
    final AppPrefs first = await AppPrefs.load();
    await first.setLibraryView(LibraryView.list);
    await first.setLibrarySort(LibrarySort.recentlyRead);

    expect(first.libraryView, LibraryView.list);
    expect(first.librarySort, LibrarySort.recentlyRead);

    final AppPrefs second = await AppPrefs.load();

    expect(second.libraryView, LibraryView.list);
    expect(second.librarySort, LibrarySort.recentlyRead);
  });

  test('every sort and view survives a reload', () async {
    for (final LibrarySort sort in LibrarySort.values) {
      await (await AppPrefs.load()).setLibrarySort(sort);
      expect((await AppPrefs.load()).librarySort, sort);
    }
    for (final LibraryView view in LibraryView.values) {
      await (await AppPrefs.load()).setLibraryView(view);
      expect((await AppPrefs.load()).libraryView, view);
    }
  });

  test('an unknown stored value falls back to the default', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          AppPrefs.libraryViewKey: 'carousel',
          AppPrefs.librarySortKey: 'byColour',
        });

    final AppPrefs prefs = await AppPrefs.load();

    expect(prefs.libraryView, LibraryView.grid);
    expect(prefs.librarySort, LibrarySort.titleAsc);
  });

  test('a stored value of the wrong type falls back to the default', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          AppPrefs.libraryViewKey: 3,
          AppPrefs.librarySortKey: true,
        });

    final AppPrefs prefs = await AppPrefs.load();

    expect(prefs.libraryView, LibraryView.grid);
    expect(prefs.librarySort, LibrarySort.titleAsc);
  });

  test('load does not throw when the platform fails to read', () async {
    SharedPreferencesAsyncPlatform.instance = _FailingPlatform(failReads: true);

    final AppPrefs prefs = await AppPrefs.load();

    expect(prefs.libraryView, LibraryView.grid);
    expect(prefs.librarySort, LibrarySort.titleAsc);
  });

  test('load does not throw when no platform is installed', () async {
    SharedPreferencesAsyncPlatform.instance = null;

    final AppPrefs prefs = await AppPrefs.load();

    expect(prefs.libraryView, LibraryView.grid);
    expect(prefs.librarySort, LibrarySort.titleAsc);
  });

  test('without storage, choices are kept for the session', () async {
    SharedPreferencesAsyncPlatform.instance = _FailingPlatform(failReads: true);
    final AppPrefs prefs = await AppPrefs.load();

    await prefs.setLibraryView(LibraryView.list);
    await prefs.setLibrarySort(LibrarySort.author);

    expect(prefs.libraryView, LibraryView.list);
    expect(prefs.librarySort, LibrarySort.author);
  });

  test('a failed write is swallowed and the value still updates', () async {
    SharedPreferencesAsyncPlatform.instance = _FailingPlatform(
      failWrites: true,
    );
    final AppPrefs prefs = await AppPrefs.load();

    await prefs.setLibraryView(LibraryView.list);
    await prefs.setLibrarySort(LibrarySort.titleDesc);

    expect(prefs.libraryView, LibraryView.list);
    expect(prefs.librarySort, LibrarySort.titleDesc);
  });

  group('theme mode', () {
    test('an empty store gives the system mode', () async {
      final AppPrefs prefs = await AppPrefs.load();

      expect(prefs.themeMode, ThemeMode.system);
      expect(prefs.themeModeListenable.value, ThemeMode.system);
    });

    test('every mode survives a reload', () async {
      for (final ThemeMode mode in ThemeMode.values) {
        await (await AppPrefs.load()).setThemeMode(mode);
        expect((await AppPrefs.load()).themeMode, mode);
      }
    });

    test('setting a mode notifies the listenable', () async {
      final AppPrefs prefs = await AppPrefs.load();
      final List<ThemeMode> seen = <ThemeMode>[];
      prefs.themeModeListenable.addListener(
        () => seen.add(prefs.themeModeListenable.value),
      );

      await prefs.setThemeMode(ThemeMode.dark);
      await prefs.setThemeMode(ThemeMode.light);

      expect(seen, <ThemeMode>[ThemeMode.dark, ThemeMode.light]);
      expect(prefs.themeMode, ThemeMode.light);
    });

    test('an unknown stored value falls back to the system mode', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            AppPrefs.themeModeKey: 'sepia',
          });

      expect((await AppPrefs.load()).themeMode, ThemeMode.system);
    });

    test('a stored value of the wrong type falls back to system', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({AppPrefs.themeModeKey: 2});

      expect((await AppPrefs.load()).themeMode, ThemeMode.system);
    });

    test('load does not throw when the platform fails to read', () async {
      SharedPreferencesAsyncPlatform.instance = _FailingPlatform(
        failReads: true,
      );

      expect((await AppPrefs.load()).themeMode, ThemeMode.system);
    });

    test('without storage, the mode is kept for the session', () async {
      SharedPreferencesAsyncPlatform.instance = _FailingPlatform(
        failReads: true,
      );
      final AppPrefs prefs = await AppPrefs.load();

      await prefs.setThemeMode(ThemeMode.dark);

      expect(prefs.themeMode, ThemeMode.dark);
    });

    test('a failed write is swallowed and the mode still updates', () async {
      SharedPreferencesAsyncPlatform.instance = _FailingPlatform(
        failWrites: true,
      );
      final AppPrefs prefs = await AppPrefs.load();

      await prefs.setThemeMode(ThemeMode.light);

      expect(prefs.themeMode, ThemeMode.light);
    });
  });

  group('reader settings', () {
    const Map<String, Object?> sample = <String, Object?>{
      'fontSize': 22,
      'lineHeight': 1.8,
      'margin': 32,
      'typeface': 'serif',
      'theme': 'sepia',
    };

    test('an empty store gives null', () async {
      expect((await AppPrefs.load()).readerSettings, isNull);
    });

    test('a set value comes back from a fresh load', () async {
      final AppPrefs first = await AppPrefs.load();
      await first.setReaderSettings(sample);

      expect(first.readerSettings, sample);
      expect((await AppPrefs.load()).readerSettings, sample);
    });

    test('a later value replaces the earlier one', () async {
      final AppPrefs prefs = await AppPrefs.load();
      await prefs.setReaderSettings(sample);
      await prefs.setReaderSettings(<String, Object?>{'fontSize': 14});

      expect((await AppPrefs.load()).readerSettings, <String, Object?>{
        'fontSize': 14,
      });
    });

    test('invalid JSON gives null without throwing', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            AppPrefs.readerSettingsKey: '{not json',
          });

      expect((await AppPrefs.load()).readerSettings, isNull);
    });

    test('JSON that is not a map gives null', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            AppPrefs.readerSettingsKey: jsonEncode(<Object?>[1, 2]),
          });

      expect((await AppPrefs.load()).readerSettings, isNull);
    });

    test('a stored value of the wrong type gives null', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            AppPrefs.readerSettingsKey: 4,
          });

      expect((await AppPrefs.load()).readerSettings, isNull);
    });

    test('load does not throw when the platform fails to read', () async {
      SharedPreferencesAsyncPlatform.instance = _FailingPlatform(
        failReads: true,
      );

      expect((await AppPrefs.load()).readerSettings, isNull);
    });

    test('without storage, the value is kept for the session', () async {
      SharedPreferencesAsyncPlatform.instance = _FailingPlatform(
        failReads: true,
      );
      final AppPrefs prefs = await AppPrefs.load();

      await prefs.setReaderSettings(sample);

      expect(prefs.readerSettings, sample);
    });

    test('a failed write is swallowed and the value is kept', () async {
      SharedPreferencesAsyncPlatform.instance = _FailingPlatform(
        failWrites: true,
      );
      final AppPrefs prefs = await AppPrefs.load();

      await prefs.setReaderSettings(sample);

      expect(prefs.readerSettings, sample);
    });

    test('the other keys still round-trip beside it', () async {
      final AppPrefs first = await AppPrefs.load();
      await first.setLibraryView(LibraryView.list);
      await first.setThemeMode(ThemeMode.dark);
      await first.setReaderSettings(sample);

      final AppPrefs second = await AppPrefs.load();

      expect(second.libraryView, LibraryView.list);
      expect(second.themeMode, ThemeMode.dark);
      expect(second.readerSettings, sample);
    });
  });
}
