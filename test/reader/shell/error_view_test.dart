import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/error_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(
  WidgetTester tester, {
  VoidCallback? onBack,
  Future<void> Function()? onRemove,
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      home: ErrorView(
        title: 'Dune',
        message: "This book couldn't be opened.",
        onBack: onBack ?? () {},
        onRemove: onRemove,
      ),
    ),
  );
}

void main() {
  group('ErrorView', () {
    testWidgets('shows the title, the message, Back and Remove', (
      WidgetTester tester,
    ) async {
      await _pump(tester, onRemove: () async {});

      expect(find.text('Dune'), findsOneWidget);
      expect(find.text("This book couldn't be opened."), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Back'), findsOneWidget);
      expect(
        find.widgetWithText(TextButton, 'Remove from library'),
        findsOneWidget,
      );
    });

    testWidgets('the message is the largest text, and the app bar has only '
        'a back arrow', (WidgetTester tester) async {
      await _pump(tester, onRemove: () async {});

      final ThemeData theme = Theme.of(tester.element(find.byType(ErrorView)));
      final Text message = tester.widget<Text>(
        find.text("This book couldn't be opened."),
      );
      final Text title = tester.widget<Text>(find.text('Dune'));
      expect(message.style?.fontSize, theme.textTheme.headlineSmall!.fontSize);
      expect(title.style?.fontSize, theme.textTheme.titleMedium!.fontSize);
      expect(message.style!.fontSize! > title.style!.fontSize!, isTrue);
      expect(message.style?.color, theme.colorScheme.onSurface);
      expect(title.style?.color, theme.colorScheme.onSurfaceVariant);

      expect(tester.widget<AppBar>(find.byType(AppBar)).title, isNull);
      expect(find.byType(BackButton), findsOneWidget);
    });

    testWidgets('Back calls onBack', (WidgetTester tester) async {
      int backs = 0;
      await _pump(tester, onBack: () => backs++);

      await tester.tap(find.widgetWithText(FilledButton, 'Back'));
      expect(backs, 1);

      await tester.tap(find.byType(BackButton));
      expect(backs, 2);
    });

    testWidgets('Remove then Cancel does not call onRemove', (
      WidgetTester tester,
    ) async {
      int removes = 0;
      await _pump(tester, onRemove: () async => removes++);

      await tester.tap(find.text('Remove from library'));
      await tester.pumpAndSettle();
      expect(find.text('Remove "Dune"?'), findsOneWidget);
      expect(find.text("It's removed from your library."), findsOneWidget);
      expect(removes, 0, reason: 'the dialog alone deletes nothing');

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Remove "Dune"?'), findsNothing);
      expect(removes, 0);
    });

    testWidgets('Remove then Remove calls onRemove once', (
      WidgetTester tester,
    ) async {
      int removes = 0;
      await _pump(tester, onRemove: () async => removes++);

      await tester.tap(find.text('Remove from library'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Remove'));
      await tester.pumpAndSettle();

      expect(removes, 1);
      expect(find.text('Remove "Dune"?'), findsNothing);
    });

    testWidgets('has no Remove button when onRemove is null', (
      WidgetTester tester,
    ) async {
      await _pump(tester);

      expect(find.text('Remove from library'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Back'), findsOneWidget);
    });
  });
}
