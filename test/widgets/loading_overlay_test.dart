import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/loading_overlay.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late BuildContext homeContext;

  final loader = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_FullScreenLoader',
  );

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Builder(
          builder: (ctx) {
            homeContext = ctx;
            return const Text('home');
          },
        ),
      ),
    );
  }

  testWidgets('hide removes the overlay and keeps a route pushed above it', (
    tester,
  ) async {
    await pumpHome(tester);
    final overlay = LoadingOverlay.of(homeContext);
    final navigator = Navigator.of(homeContext);

    overlay.show();
    await tester.pump();
    expect(loader, findsOneWidget);

    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const Text('reader')),
    );
    await tester.pumpAndSettle();

    overlay.hide();
    await tester.pumpAndSettle();

    expect(find.text('reader'), findsOneWidget);
    expect(loader, findsNothing);

    navigator.pop();
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(find.text('reader'), findsNothing);
    expect(loader, findsNothing);
  });

  testWidgets('show then hide with nothing above returns to home', (
    tester,
  ) async {
    await pumpHome(tester);
    final overlay = LoadingOverlay.of(homeContext);

    overlay.show();
    await tester.pump();
    expect(loader, findsOneWidget);

    overlay.hide();
    await tester.pumpAndSettle();

    expect(loader, findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('the loader is a themed card with a labelled M3 indicator', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpHome(tester);

    LoadingOverlay.of(homeContext).show();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.descendant(
        of: loader,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    expect(
      find.descendant(of: loader, matching: find.byType(Image)),
      findsNothing,
    );

    final card = tester.widget<Card>(
      find.descendant(of: loader, matching: find.byType(Card)),
    );
    expect(card.color, Theme.of(homeContext).colorScheme.surfaceContainerHigh);
    semantics.dispose();
  });

  testWidgets('a second hide is a no-op', (tester) async {
    await pumpHome(tester);
    final overlay = LoadingOverlay.of(homeContext);

    overlay.show();
    await tester.pump();
    overlay.hide();
    await tester.pumpAndSettle();

    expect(overlay.hide, returnsNormally);
    await tester.pumpAndSettle();

    expect(loader, findsNothing);
    expect(find.text('home'), findsOneWidget);
  });
}
