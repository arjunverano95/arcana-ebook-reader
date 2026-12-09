import 'package:material_ui/material_ui.dart';

/// One text encoding the reader can convert a TXT or PalmDOC book with.
@immutable
class TextEncodingOption {
  const TextEncodingOption(this.label, this.name, this.script);

  /// The formats library's codec label (a `TextCodec.name`), passed to
  /// `prepareImport`.
  final String label;

  /// What the list shows.
  final String name;

  /// The secondary line: the script or language the encoding is for.
  final String script;
}

/// Every encoding the formats library decodes, in the order the picker lists
/// them. Big5 is not here: the library has no codec for it.
const List<TextEncodingOption> textEncodings = <TextEncodingOption>[
  TextEncodingOption('utf-8', 'UTF-8', 'Unicode'),
  TextEncodingOption('utf-16le', 'UTF-16LE', 'Unicode'),
  TextEncodingOption('utf-16be', 'UTF-16BE', 'Unicode'),
  TextEncodingOption('windows-1252', 'windows-1252', 'Western European'),
  TextEncodingOption('windows-1250', 'windows-1250', 'Central European'),
  TextEncodingOption('windows-1251', 'windows-1251', 'Cyrillic'),
  TextEncodingOption('koi8-r', 'KOI8-R', 'Russian'),
  TextEncodingOption('shift_jis', 'Shift_JIS', 'Japanese'),
  TextEncodingOption('euc-jp', 'EUC-JP', 'Japanese'),
  TextEncodingOption('gbk', 'GBK', 'Simplified Chinese'),
  TextEncodingOption('euc-kr', 'EUC-KR', 'Korean'),
];

/// Asks which of [textEncodings] a book was saved in. Returns the option's
/// label, or null when the reader cancels or taps outside.
Future<String?> showTextEncodingPicker(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: const Text('Text encoding'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'If the text looks garbled, pick the encoding it was saved in.',
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  for (final TextEncodingOption option in textEncodings)
                    ListTile(
                      title: Text(option.name),
                      subtitle: Text(option.script),
                      onTap: () => Navigator.of(context).pop(option.label),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}
