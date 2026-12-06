import 'package:arcana_ebook_reader/screens/about.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// A stand-in for url_launcher's launchUrl that records each call.
class _FakeLauncher {
  final List<(Uri, LaunchMode)> calls = <(Uri, LaunchMode)>[];

  /// What the next call does: returns this, or throws when [error] is set.
  bool result = true;
  Object? error;

  Future<bool> call(Uri url, {LaunchMode mode = LaunchMode.platformDefault}) {
    calls.add((url, mode));
    final Object? failure = error;
    if (failure != null) return Future<bool>.error(failure);
    return Future<bool>.value(result);
  }
}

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

    testWidgets('the rows read Privacy policy, Terms of use, Licences', (
      WidgetTester tester,
    ) async {
      await _open(tester);

      double top(String title) => tester.getTopLeft(find.text(title)).dy;
      expect(top('Privacy policy'), lessThan(top('Terms of use')));
      expect(top('Terms of use'), lessThan(top('Licences')));

      Finder icon(String title, IconData data) => find.descendant(
        of: find.widgetWithText(ListTile, title),
        matching: find.byIcon(data),
      );
      expect(icon('Privacy policy', Icons.open_in_new), findsOneWidget);
      expect(icon('Terms of use', Icons.open_in_new), findsOneWidget);
      expect(icon('Licences', Icons.chevron_right), findsOneWidget);
    });

    testWidgets('the Privacy policy row opens the hosted page', (
      WidgetTester tester,
    ) async {
      final _FakeLauncher launcher = _FakeLauncher();
      await _open(tester, home: AboutScreen(openLink: launcher.call));

      await tester.tap(find.text('Privacy policy'));
      await tester.pump();

      expect(launcher.calls, hasLength(1));
      expect(
        launcher.calls.single.$1,
        Uri.parse('https://api.waifucollection.com/arcana/privacy'),
      );
      expect(launcher.calls.single.$2, LaunchMode.externalApplication);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('the Terms of use row opens the hosted page', (
      WidgetTester tester,
    ) async {
      final _FakeLauncher launcher = _FakeLauncher();
      await _open(tester, home: AboutScreen(openLink: launcher.call));

      await tester.tap(find.text('Terms of use'));
      await tester.pump();

      expect(launcher.calls, hasLength(1));
      expect(
        launcher.calls.single.$1,
        Uri.parse('https://api.waifucollection.com/arcana/terms'),
      );
      expect(launcher.calls.single.$2, LaunchMode.externalApplication);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a page that will not open shows where it is', (
      WidgetTester tester,
    ) async {
      final _FakeLauncher launcher = _FakeLauncher()..result = false;
      await _open(tester, home: AboutScreen(openLink: launcher.call));

      await tester.tap(find.text('Privacy policy'));
      await tester.pump();

      expect(
        find.text(
          "Couldn't open the page. It's at "
          'https://api.waifucollection.com/arcana/privacy',
        ),
        findsOneWidget,
      );
    });

    testWidgets('no browser to open the page shows where it is', (
      WidgetTester tester,
    ) async {
      final _FakeLauncher launcher = _FakeLauncher()
        ..error = PlatformException(code: 'ACTIVITY_NOT_FOUND');
      await _open(tester, home: AboutScreen(openLink: launcher.call));

      await tester.tap(find.text('Terms of use'));
      await tester.pump();

      expect(
        find.text(
          "Couldn't open the page. It's at "
          'https://api.waifucollection.com/arcana/terms',
        ),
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
      expect(sizes['Terms of use'], greaterThanOrEqualTo(14));
      expect(sizes['Licences'], greaterThanOrEqualTo(14));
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
  });

  group('targets and labels', () {
    testWidgets('About meets the guides', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await _open(tester);

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}
