import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The bundled privacy policy. Paragraphs are split by a blank line; the
/// first is the page heading, and a `**lead-in**` at the start of a paragraph
/// is shown bold. Each `[insert — …]` is a placeholder for a value the owner
/// has not given yet.
const String privacyPolicyText = '''
Privacy policy for Arcana Ebook Reader

Last updated: [insert — the date you publish it]

Arcana Ebook Reader ("Arcana") is an ebook reader for Android, published by [insert — the developer name exactly as on the Play listing].

**What Arcana collects.** Nothing. Arcana has no accounts, no analytics, no crash reporting and no advertising. It doesn't connect to the internet, and it doesn't send, share or sell any information about you or about what you read.

**Your books.** When you import a book, Arcana copies it into its own private storage on your device. Your library, reading positions, bookmarks and settings are kept in the same storage. None of it leaves your device, and Arcana doesn't take part in Android's cloud backup.

**Permissions.** Arcana asks for none. You choose each book through Android's file picker or "Open with", which gives Arcana only the file you picked.

**Keeping and deleting.** Removing a book in Arcana deletes its copy, cover, reading position and bookmarks. Uninstalling Arcana, or clearing its storage in Android's settings, deletes everything Arcana holds. The original files you imported from are never changed or deleted.

**Security.** Everything Arcana stores is in its app-private storage, which other apps can't read.

**Children.** Arcana isn't directed at children, and it collects no data from anyone.

**Changes.** If this policy changes, the new version is posted at this address with a new date.

**Contact.** [insert — privacy contact email]
''';

/// The privacy policy, on a page that scrolls.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    final List<String> paragraphs = privacyPolicyText
        .trim()
        .split('\n\n')
        .map((String paragraph) => paragraph.trim())
        .toList();
    final TextStyle? bodyStyle = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurface,
    );

    final List<Widget> children = <Widget>[
      Text(
        paragraphs.first,
        style: theme.textTheme.titleLarge?.copyWith(
          color: theme.colorScheme.onSurface,
        ),
      ),
    ];
    for (final String paragraph in paragraphs.skip(1)) {
      children.add(SizedBox(height: space.md));
      children.add(_paragraph(paragraph, bodyStyle));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Privacy policy')),
      body: SafeArea(
        child: ListView(padding: EdgeInsets.all(space.md), children: children),
      ),
    );
  }

  /// One paragraph. A leading `**lead-in**` renders bold, then the rest in
  /// normal weight.
  Widget _paragraph(String paragraph, TextStyle? style) {
    final RegExpMatch? lead = RegExp(r'^\*\*(.+?)\*\*').firstMatch(paragraph);
    if (lead == null) return Text(paragraph, style: style);
    return Text.rich(
      TextSpan(
        children: <InlineSpan>[
          TextSpan(
            text: lead.group(1),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          TextSpan(text: paragraph.substring(lead.end)),
        ],
      ),
      style: style,
    );
  }
}
