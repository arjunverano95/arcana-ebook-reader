import 'dart:async';

import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/version.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// The app's name, its version, what it collects, the privacy policy and
/// terms of use (hosted pages it opens in the browser) and the open-source
/// licences.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key, this.openLink});

  /// Opens a link. Tests pass a fake; the app uses url_launcher's launchUrl.
  final Future<bool> Function(Uri url, {LaunchMode mode})? openLink;

  static const String _appName = 'Arcana Ebook Reader';
  static const String _privacyUrl =
      'https://api.waifucollection.com/arcana/privacy';
  static const String _termsUrl =
      'https://api.waifucollection.com/arcana/terms';

  /// [appVersion] as people read it: "1.0.0 (1)" for "1.0.0+1".
  static String get _versionLabel {
    final List<String> parts = appVersion.split('+');
    return parts.length < 2 ? parts.first : '${parts.first} (${parts[1]})';
  }

  /// Opens [url] in the browser. When that fails, says where the page is.
  Future<void> _open(BuildContext context, String url) async {
    final Future<bool> Function(Uri url, {LaunchMode mode}) open =
        openLink ?? launchUrl;
    bool opened;
    try {
      opened = await open(Uri.parse(url), mode: LaunchMode.externalApplication);
    } on Exception {
      opened = false;
    }
    if (opened || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text("Couldn't open the page. It's at $url")),
    );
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
              trailing: const Icon(
                Icons.open_in_new,
                semanticLabel: 'Opens in your browser',
              ),
              onTap: () => unawaited(_open(context, _privacyUrl)),
            ),
            ListTile(
              title: const Text('Terms of use'),
              trailing: const Icon(
                Icons.open_in_new,
                semanticLabel: 'Opens in your browser',
              ),
              onTap: () => unawaited(_open(context, _termsUrl)),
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
