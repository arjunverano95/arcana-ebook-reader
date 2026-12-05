import 'package:arcana_ebook_reader/formats/src/text/codecs.dart';
import 'package:arcana_ebook_reader/reader/text/text_encoding_action.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const List<String> _names = <String>[
  'UTF-8',
  'UTF-16LE',
  'UTF-16BE',
  'windows-1252',
  'windows-1250',
  'windows-1251',
  'KOI8-R',
  'Shift_JIS',
  'EUC-JP',
  'GBK',
  'EUC-KR',
];

/// An app with a button that opens the picker and stores what it returns.
Widget _app(void Function(String?) onResult) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () async =>
              onResult(await showTextEncodingPicker(context)),
          child: const Text('open'),
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  // Tall enough for the whole list.
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 2400);
  addTearDown(tester.view.reset);
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the title, the line and the encodings in order', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_app((_) {}));
    await _open(tester);
    expect(find.text('Text encoding'), findsOneWidget);
    expect(
      find.text(
        'If the text looks garbled, pick the encoding it was saved in.',
      ),
      findsOneWidget,
    );
    double previous = -1;
    for (final TextEncodingOption option in textEncodings) {
      final Finder tile = find.widgetWithText(ListTile, option.name);
      expect(tile, findsOneWidget, reason: option.name);
      expect(
        find.descendant(of: tile, matching: find.text(option.script)),
        findsOneWidget,
        reason: option.name,
      );
      final double top = tester.getTopLeft(tile).dy;
      expect(top, greaterThan(previous), reason: option.name);
      previous = top;
    }
    expect(textEncodings.map((TextEncodingOption o) => o.name), _names);
    expect(find.text('Cancel'), findsOneWidget);
  });

  testWidgets('tapping an encoding returns its label', (
    WidgetTester tester,
  ) async {
    String? result = 'unset';
    await tester.pumpWidget(_app((String? v) => result = v));
    await _open(tester);
    await tester.tap(find.text('windows-1251'));
    await tester.pumpAndSettle();
    expect(result, 'windows-1251');
    expect(find.text('Text encoding'), findsNothing);
  });

  testWidgets('Cancel returns null', (WidgetTester tester) async {
    String? result = 'unset';
    await tester.pumpWidget(_app((String? v) => result = v));
    await _open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('a tap outside returns null', (WidgetTester tester) async {
    String? result = 'unset';
    await tester.pumpWidget(_app((String? v) => result = v));
    await _open(tester);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.text('Text encoding'), findsNothing);
  });

  test('every label resolves to the library codec of that name', () {
    for (final TextEncodingOption option in textEncodings) {
      expect(
        codecForLabel(option.label)?.name,
        option.label,
        reason: option.label,
      );
    }
    expect(
      textEncodings.map((TextEncodingOption o) => o.label),
      isNot(contains('big5')),
    );
    expect(codecForLabel('big5'), isNull);
  });
}
