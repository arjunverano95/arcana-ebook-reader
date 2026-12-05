import 'package:arcana_ebook_reader/screens/privacy_policy.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/version.dart';
import 'package:material_ui/material_ui.dart';

/// The app's name, its version, what it collects, the privacy policy and the
/// open-source licences.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const String _appName = 'Arcana Ebook Reader';

  /// [appVersion] as people read it: "1.0.0 (1)" for "1.0.0+1".
  static String get _versionLabel {
    final List<String> parts = appVersion.split('+');
    return parts.length < 2 ? parts.first : '${parts.first} (${parts[1]})';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    final EdgeInsets inset = EdgeInsets.symmetric(horizontal: space.md);
    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.symmetric(vertical: space.md),
          children: <Widget>[
            Padding(
              padding: inset,
              child: Text(
                _appName,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            SizedBox(height: space.xxs),
            Padding(
              padding: inset,
              child: Text(
                'Version $_versionLabel',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            SizedBox(height: space.md),
            Padding(
              padding: inset,
              child: Text(
                'Arcana collects no data. Your books stay on your device.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            SizedBox(height: space.md),
            ListTile(
              title: const Text('Privacy policy'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) =>
                      const PrivacyPolicyScreen(),
                ),
              ),
            ),
            ListTile(
              title: const Text('Licences'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showLicensePage(
                context: context,
                applicationName: _appName,
                applicationVersion: _versionLabel,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
