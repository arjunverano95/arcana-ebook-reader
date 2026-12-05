import 'package:arcana_ebook_reader/screens/about.dart';
import 'package:arcana_ebook_reader/screens/privacy_policy.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Pumps [home] on a 360 x 800 dp screen, the size the app is locked to.
Future<void> _open(
  WidgetTester tester, {
  Widget home = const AboutScreen(),
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      builder: (BuildContext context, Widget? child) {
        return MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
      },
      home: home,
    ),
  );
  await tester.pump();
}

/// Every paragraph's text size, keyed by its plain text.
Map<String, double> _sizes(WidgetTester tester) {
  final Map<String, double> sizes = <String, double>{};
  for (final RenderParagraph paragraph
      in tester.allRenderObjects.whereType<RenderParagraph>()) {
    final String text = paragraph.text.toPlainText();
    final double? size = paragraph.text.style?.fontSize;
    expect(size, isNotNull, reason: 'no size for "$text"');
    expect(size, greaterThanOrEqualTo(12), reason: '"$text" is too small');
    sizes[text] = size!;
  }
  return sizes;
}

Future<void> _scrollToEnd(WidgetTester tester) async {
  await tester.drag(find.byType(ListView), const Offset(0, -6000));
  await tester.pumpAndSettle();
}

void main() {
  group('About (R5)', () {
    testWidgets('shows the name, the version and the no-data line', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      expect(find.text('About'), findsOneWidget);
      expect(find.text('Arcana Ebook Reader'), findsOneWidget);
      expect(find.text('Version 1.0.0 (1)'), findsOneWidget);
      expect(
        find.text('Arcana collects no data. Your books stay on your device.'),
        findsOneWidget,
      );
    });

    testWidgets('the Privacy policy row opens the bundled text', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      await tester.tap(find.text('Privacy policy'));
      await tester.pumpAndSettle();

      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);
      expect(
        find.text('Privacy policy for Arcana Ebook Reader'),
        findsOneWidget,
      );
      expect(
        find.textContaining('What Arcana collects.', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('the Licences row opens the licence page', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      await tester.tap(find.text('Licences'));
      // The page shows a spinner while it loads, so it never settles.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(LicensePage), findsOneWidget);
    });
  });

  group('privacy policy (R5)', () {
    testWidgets('shows every paragraph, with the placeholders as written', (
      WidgetTester tester,
    ) async {
      await _open(tester, home: const PrivacyPolicyScreen());

      expect(find.text('Privacy policy'), findsOneWidget);
      expect(
        find.text('Privacy policy for Arcana Ebook Reader'),
        findsOneWidget,
      );
      expect(
        find.text('Last updated: [insert — the date you publish it]'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'published by [insert — the developer name exactly as on the Play '
          'listing].',
        ),
        findsOneWidget,
      );
      for (final String lead in <String>[
        'What Arcana collects.',
        'Your books.',
        'Permissions.',
        'Keeping and deleting.',
        'Security.',
        'Children.',
        'Changes.',
        'Contact.',
      ]) {
        await tester.scrollUntilVisible(
          find.textContaining(lead, findRichText: true),
          200,
          scrollable: find.byType(Scrollable),
        );
        expect(
          find.textContaining(lead, findRichText: true),
          findsOneWidget,
          reason: lead,
        );
      }
      expect(
        find.textContaining(
          '[insert — privacy contact email]',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('a lead-in is bold and the rest of its paragraph is not', (
      WidgetTester tester,
    ) async {
      await _open(tester, home: const PrivacyPolicyScreen());

      final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
        find.textContaining('What Arcana collects.', findRichText: true),
      );
      // Text.rich wraps the paragraph's own span in one carrying the style.
      final TextSpan root = paragraph.text as TextSpan;
      final List<InlineSpan> spans =
          (root.children!.single as TextSpan).children!;

      expect(spans, hasLength(2));
      expect((spans[0] as TextSpan).text, 'What Arcana collects.');
      expect((spans[0] as TextSpan).style?.fontWeight, FontWeight.w700);
      expect((spans[1] as TextSpan).text, startsWith(' Nothing.'));
      expect((spans[1] as TextSpan).style, isNull);
    });
  });

  group('text sizes', () {
    testWidgets('About titles are 16 dp or more and the rest 14 dp', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      final Map<String, double> sizes = _sizes(tester);
      expect(sizes['About'], greaterThanOrEqualTo(16));
      expect(sizes['Arcana Ebook Reader'], greaterThanOrEqualTo(16));
      expect(sizes['Version 1.0.0 (1)'], greaterThanOrEqualTo(14));
      expect(
        sizes['Arcana collects no data. Your books stay on your device.'],
        greaterThanOrEqualTo(14),
      );
      expect(sizes['Privacy policy'], greaterThanOrEqualTo(14));
      expect(sizes['Licences'], greaterThanOrEqualTo(14));
    });

    testWidgets('the policy page text is at or above its minimums', (
      WidgetTester tester,
    ) async {
      await _open(tester, home: const PrivacyPolicyScreen());

      final Map<String, double> sizes = _sizes(tester);
      expect(sizes['Privacy policy'], greaterThanOrEqualTo(16));
      expect(
        sizes['Privacy policy for Arcana Ebook Reader'],
        greaterThanOrEqualTo(16),
      );
      for (final MapEntry<String, double> entry in sizes.entries) {
        if (entry.key == 'Privacy policy') continue;
        expect(entry.value, greaterThanOrEqualTo(14), reason: entry.key);
      }
    });
  });

  group('2x text', () {
    testWidgets('About fits', (WidgetTester tester) async {
      await _open(tester, textScale: 2.0);
      expect(tester.takeException(), isNull);

      await _scrollToEnd(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Licences'), findsOneWidget);
    });

    testWidgets('the policy page fits', (WidgetTester tester) async {
      await _open(tester, home: const PrivacyPolicyScreen(), textScale: 2.0);
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.textContaining('privacy contact email', findRichText: true),
        500,
        scrollable: find.byType(Scrollable),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('targets and labels', () {
    for (final bool policy in <bool>[false, true]) {
      testWidgets('${policy ? 'the policy page' : 'About'} meets the guides', (
        WidgetTester tester,
      ) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        await _open(
          tester,
          home: policy ? const PrivacyPolicyScreen() : const AboutScreen(),
        );

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }
  });
}
