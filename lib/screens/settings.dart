import 'dart:async';

import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/screens/about.dart';
import 'package:arcana_ebook_reader/settings/app_prefs.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The app's settings: how it looks, and the way to the About page.
///
/// [prefs] is a seam for tests. It defaults to the app's own.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.prefs});

  final AppPrefs? prefs;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    final AppPrefs appPrefs = prefs ?? env.prefs;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.symmetric(vertical: space.xs),
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(space.md, space.sm, space.md, 0),
              child: Text(
                'Appearance',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            ValueListenableBuilder<ThemeMode>(
              valueListenable: appPrefs.themeModeListenable,
              builder: (BuildContext context, ThemeMode mode, Widget? _) {
                return RadioGroup<ThemeMode>(
                  groupValue: mode,
                  onChanged: (ThemeMode? value) {
                    if (value != null) unawaited(appPrefs.setThemeMode(value));
                  },
                  child: const Column(
                    children: <Widget>[
                      RadioListTile<ThemeMode>(
                        value: ThemeMode.system,
                        title: Text('System'),
                      ),
                      RadioListTile<ThemeMode>(
                        value: ThemeMode.light,
                        title: Text('Light'),
                      ),
                      RadioListTile<ThemeMode>(
                        value: ThemeMode.dark,
                        title: Text('Dark'),
                      ),
                    ],
                  ),
                );
              },
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                space.md,
                space.xs,
                space.md,
                space.md,
              ),
              child: Text(
                'Reading settings, such as text size, are in the reader.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            ListTile(
              title: const Text('About Arcana'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) => const AboutScreen(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
