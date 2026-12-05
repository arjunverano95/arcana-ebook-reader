import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/widgets/book_actions_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_books.dart';

/// Records the calls the sheet makes, and answers each with [favoriteResult] or
/// [deleteResult].
class _Calls {
  _Calls({
    this.favoriteResult = const DbOk<void>(null),
    this.deleteResult = const DbOk<void>(null),
  });

  final DbResult<void> favoriteResult;
  final DbResult<void> deleteResult;
  final List<(String, bool)> favorites = <(String, bool)>[];
  final List<String> deletes = <String>[];

  Future<DbResult<void>> setFavorite(String id, bool favorite) async {
    favorites.add((id, favorite));
    return favoriteResult;
  }

  Future<DbResult<void>> deleteBook(String id) async {
    deletes.add(id);
    return deleteResult;
  }
}

Future<void> _openSheet(
  WidgetTester tester,
  _Calls calls, {
  Book? book,
  double textScale = 1.0,
}) async {
  final Book target = book ?? testBook();
  await pumpBookApp(
    tester,
    Builder(
      builder: (BuildContext context) {
        return Center(
          child: FilledButton(
            onPressed: () => showBookActionsSheet(
              context,
              book: target,
              setFavorite: calls.setFavorite,
              deleteBook: calls.deleteBook,
            ),
            child: const Text('Open'),
          ),
        );
      },
    ),
    textScale: textScale,
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  const DbFailure<void> failure = DbFailure<void>(DbFailureReason.unknown);

  group('Favorite', () {
    testWidgets('favorites a book that is not a favorite', (
      WidgetTester tester,
    ) async {
      final _Calls calls = _Calls();
      await _openSheet(tester, calls);

      expect(find.text('Favorite'), findsOneWidget);
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
      await tester.tap(find.text('Favorite'));
      await tester.pumpAndSettle();

      expect(calls.favorites, <(String, bool)>[('book-1', true)]);
      expect(calls.deletes, isEmpty);
      expect(find.text('Favorite'), findsNothing);
    });

    testWidgets('unfavorites a favorite', (WidgetTester tester) async {
      final _Calls calls = _Calls();
      await _openSheet(tester, calls, book: testBook(favorite: 1));

      expect(find.text('Unfavorite'), findsOneWidget);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      await tester.tap(find.text('Unfavorite'));
      await tester.pumpAndSettle();

      expect(calls.favorites, <(String, bool)>[('book-1', false)]);
    });

    testWidgets('a failure says so in a snackbar', (WidgetTester tester) async {
      final _Calls calls = _Calls(favoriteResult: failure);
      await _openSheet(tester, calls);

      await tester.tap(find.text('Favorite'));
      await tester.pumpAndSettle();

      expect(find.text("Couldn't update the book."), findsOneWidget);
      expect(find.text("Couldn't delete the book."), findsNothing);
    });

    testWidgets('a success shows no snackbar', (WidgetTester tester) async {
      final _Calls calls = _Calls();
      await _openSheet(tester, calls);

      await tester.tap(find.text('Favorite'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('Delete', () {
    testWidgets('asks first, and Cancel deletes nothing', (
      WidgetTester tester,
    ) async {
      final _Calls calls = _Calls();
      await _openSheet(tester, calls);

      await tester.tap(find.widgetWithText(ListTile, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Delete "Dune"?'), findsOneWidget);
      expect(
        find.text('This removes the book and its file from this device.'),
        findsOneWidget,
      );
      expect(calls.deletes, isEmpty);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(calls.deletes, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a confirmed Delete deletes the book once', (
      WidgetTester tester,
    ) async {
      final _Calls calls = _Calls();
      await _openSheet(tester, calls);

      await tester.tap(find.widgetWithText(ListTile, 'Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(calls.deletes, <String>['book-1']);
      expect(calls.favorites, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a failure says so in a snackbar', (WidgetTester tester) async {
      final _Calls calls = _Calls(deleteResult: failure);
      await _openSheet(tester, calls);

      await tester.tap(find.widgetWithText(ListTile, 'Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text("Couldn't delete the book."), findsOneWidget);
      expect(find.text("Couldn't update the book."), findsNothing);
    });

    testWidgets('the confirm button reads against its error fill', (
      WidgetTester tester,
    ) async {
      final _Calls calls = _Calls();
      await _openSheet(tester, calls);
      await tester.tap(find.widgetWithText(ListTile, 'Delete'));
      await tester.pumpAndSettle();

      final ColorScheme colors = Theme.of(
        tester.element(find.byType(AlertDialog)),
      ).colorScheme;
      final FilledButton button = tester.widget(
        find.widgetWithText(FilledButton, 'Delete'),
      );
      final ButtonStyle style = button.style!;
      expect(style.backgroundColor!.resolve(<WidgetState>{}), colors.error);
      expect(style.foregroundColor!.resolve(<WidgetState>{}), colors.onError);
    });
  });

  group('dismissing', () {
    testWidgets('closing the sheet changes nothing', (
      WidgetTester tester,
    ) async {
      final _Calls calls = _Calls();
      await _openSheet(tester, calls);

      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();

      expect(find.text('Favorite'), findsNothing);
      expect(calls.favorites, isEmpty);
      expect(calls.deletes, isEmpty);
    });
  });

  group('text scale (R3)', () {
    testWidgets('the sheet and the dialog fit at 2x on 360 x 800', (
      WidgetTester tester,
    ) async {
      final _Calls calls = _Calls();
      await _openSheet(
        tester,
        calls,
        book: testBook(
          title: 'The Hitchhiker\'s Guide to the Galaxy, Complete',
        ),
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Favorite'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Delete'), findsOneWidget);

      await tester.tap(find.widgetWithText(ListTile, 'Delete'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    });
  });

  group('targets (R9)', () {
    testWidgets('the sheet meets the Android and labelled guidelines', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final _Calls calls = _Calls();
      await _openSheet(tester, calls);

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('the dialog meets the Android and labelled guidelines', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final _Calls calls = _Calls();
      await _openSheet(tester, calls);
      await tester.tap(find.widgetWithText(ListTile, 'Delete'));
      await tester.pumpAndSettle();

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}
