import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/widgets/book_card.dart';
import 'package:arcana_ebook_reader/widgets/book_cover.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_books.dart';

const double _cellWidth = 158;

/// A grid card in a cell sized the way the Library sizes it.
Widget _gridCell(
  Book book, {
  BookCardEmphasis emphasis = BookCardEmphasis.standard,
  VoidCallback? onOpen,
  VoidCallback? onActions,
}) {
  return Builder(
    builder: (BuildContext context) {
      return Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _cellWidth,
          height: BookCard.gridExtent(context, _cellWidth, emphasis: emphasis),
          child: BookCard(
            book: book,
            emphasis: emphasis,
            onOpen: onOpen ?? () {},
            onActions: onActions,
          ),
        ),
      );
    },
  );
}

Widget _listCard(
  Book book, {
  BookCardEmphasis emphasis = BookCardEmphasis.standard,
  VoidCallback? onOpen,
  VoidCallback? onActions,
}) {
  return BookCard(
    book: book,
    layout: BookCardLayout.list,
    emphasis: emphasis,
    onOpen: onOpen ?? () {},
    onActions: onActions,
  );
}

double _fontSize(WidgetTester tester, Finder text) {
  return tester.renderObject<RenderParagraph>(text).text.style!.fontSize!;
}

const String _longTitle =
    'The Hitchhiker\'s Guide to the Galaxy and Other Very Long Titles';
const String _longAuthor = 'Douglas Noel Adams and a Long Co-Author Name';

void main() {
  group('displayAuthor', () {
    test('a missing author reads "Unknown author"', () {
      for (final String? missing in <String?>[
        null,
        '',
        '  ',
        'Unknown Author',
        'Unknown author',
      ]) {
        expect(displayAuthor(missing), 'Unknown author', reason: '"$missing"');
      }
    });

    test('a real author is shown as stored', () {
      expect(displayAuthor('Frank Herbert'), 'Frank Herbert');
      expect(displayAuthor(' Frank Herbert '), ' Frank Herbert ');
    });

    testWidgets('a card with a missing author shows "Unknown author"', (
      WidgetTester tester,
    ) async {
      await pumpBookApp(tester, _gridCell(testBook(author: 'Unknown Author')));

      expect(find.text('Unknown author'), findsOneWidget);
      expect(find.text('Unknown Author'), findsNothing);
    });
  });

  group('text sizes (R2)', () {
    for (final BookCardLayout layout in BookCardLayout.values) {
      testWidgets('${layout.name}: title 16+, secondary 14+, none under 12', (
        WidgetTester tester,
      ) async {
        final Book book = testBook(progress: 0.42);
        await pumpBookApp(
          tester,
          layout == BookCardLayout.grid
              ? _gridCell(book)
              : _listCard(book, onActions: () {}),
        );

        expect(
          _fontSize(tester, find.text('Dune').last),
          greaterThanOrEqualTo(16),
        );
        expect(
          _fontSize(tester, find.text('Frank Herbert')),
          greaterThanOrEqualTo(14),
        );
        expect(_fontSize(tester, find.text('42%')), greaterThanOrEqualTo(14));

        final Finder texts = find.descendant(
          of: find.byType(BookCard),
          matching: find.byType(Text),
        );
        expect(texts, findsWidgets);
        for (final Element element in texts.evaluate()) {
          final Finder one = find.byElementPredicate(
            (Element e) => e == element,
          );
          expect(
            _fontSize(tester, one),
            greaterThanOrEqualTo(12),
            reason: (element.widget as Text).data,
          );
        }
      });
    }
  });

  group('text scale (R3)', () {
    final Book started = testBook(
      title: _longTitle,
      author: _longAuthor,
      progress: 1.0,
    );
    for (final double scale in <double>[1.0, 2.0]) {
      testWidgets('grid card fits its extent at ${scale}x', (
        WidgetTester tester,
      ) async {
        await pumpBookApp(tester, _gridCell(started), textScale: scale);
        expect(tester.takeException(), isNull);
      });

      testWidgets('lead grid card fits its extent at ${scale}x', (
        WidgetTester tester,
      ) async {
        await pumpBookApp(
          tester,
          _gridCell(started, emphasis: BookCardEmphasis.lead),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('list card fits at ${scale}x', (WidgetTester tester) async {
        await pumpBookApp(
          tester,
          SingleChildScrollView(child: _listCard(started, onActions: () {})),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the extent grows with the text scale', (
      WidgetTester tester,
    ) async {
      late double normal;
      late double doubled;
      await pumpBookApp(
        tester,
        Builder(
          builder: (BuildContext context) {
            normal = BookCard.gridExtent(context, _cellWidth);
            return const SizedBox.shrink();
          },
        ),
      );
      await pumpBookApp(
        tester,
        Builder(
          builder: (BuildContext context) {
            doubled = BookCard.gridExtent(context, _cellWidth);
            return const SizedBox.shrink();
          },
        ),
        textScale: 2.0,
      );

      expect(normal, greaterThan(_cellWidth * 1.5));
      expect(doubled, greaterThan(normal));
    });

    testWidgets('a list card with a cover fits at 2x', (
      WidgetTester tester,
    ) async {
      final List<int> png = await encodePng(tester);
      await pumpBookApp(
        tester,
        SingleChildScrollView(
          child: _listCard(
            testBook(cover: png, progress: 0.5),
            onActions: () {},
          ),
        ),
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('layout (R4)', () {
    testWidgets('the grid cover is 2:3 and fills the cell width', (
      WidgetTester tester,
    ) async {
      await pumpBookApp(tester, _gridCell(testBook()));

      final Size cover = tester.getSize(find.byType(BookCover));
      expect(cover.width, _cellWidth);
      expect(cover.height, closeTo(_cellWidth * 1.5, 0.01));
      final AspectRatio ratio = tester.widget<AspectRatio>(
        find.descendant(
          of: find.byType(BookCover),
          matching: find.byType(AspectRatio),
        ),
      );
      expect(ratio.aspectRatio, closeTo(2 / 3, 1e-9));
    });

    testWidgets('the list cover is 2:3 and 48 dp wide', (
      WidgetTester tester,
    ) async {
      await pumpBookApp(tester, _listCard(testBook()));

      final Size cover = tester.getSize(find.byType(BookCover));
      expect(cover.width, 48);
      expect(cover.height, closeTo(72, 0.01));
    });

    testWidgets(
      'the title takes 2 lines and the author 1, each with an ellipsis',
      (WidgetTester tester) async {
        await pumpBookApp(
          tester,
          _gridCell(testBook(title: _longTitle, author: _longAuthor)),
        );

        final Text title = tester.widget<Text>(find.text(_longTitle).last);
        final Text author = tester.widget<Text>(find.text(_longAuthor));
        expect(title.maxLines, 2);
        expect(title.overflow, TextOverflow.ellipsis);
        expect(author.maxLines, 1);
        expect(author.overflow, TextOverflow.ellipsis);
      },
    );

    for (final BookCardLayout layout in BookCardLayout.values) {
      testWidgets(
        '${layout.name}: a started book shows its progress and "42%"',
        (WidgetTester tester) async {
          final Book book = testBook(progress: 0.42);
          await pumpBookApp(
            tester,
            layout == BookCardLayout.grid ? _gridCell(book) : _listCard(book),
          );

          final LinearProgressIndicator bar = tester.widget(
            find.byType(LinearProgressIndicator),
          );
          expect(bar.value, 0.42);
          expect(find.text('42%'), findsOneWidget);
        },
      );

      for (final double? progress in <double?>[null, 0.0]) {
        testWidgets('${layout.name}: progress $progress shows no bar', (
          WidgetTester tester,
        ) async {
          final Book book = testBook(progress: progress);
          await pumpBookApp(
            tester,
            layout == BookCardLayout.grid ? _gridCell(book) : _listCard(book),
          );

          expect(find.byType(LinearProgressIndicator), findsNothing);
          expect(find.textContaining('%'), findsNothing);
        });
      }
    }

    testWidgets('a book with no cover gets a placeholder showing its title', (
      WidgetTester tester,
    ) async {
      await pumpBookApp(tester, _gridCell(testBook(title: 'Dune')));

      expect(
        find.descendant(
          of: find.byType(BookCover),
          matching: find.text('Dune'),
        ),
        findsOneWidget,
      );
    });
  });

  group('actions', () {
    testWidgets('a tap opens the book', (WidgetTester tester) async {
      int opened = 0;
      await pumpBookApp(tester, _gridCell(testBook(), onOpen: () => opened++));

      await tester.tap(find.byType(BookCard));
      expect(opened, 1);
    });

    testWidgets('a list tap opens the book', (WidgetTester tester) async {
      int opened = 0;
      await pumpBookApp(
        tester,
        _listCard(testBook(), onOpen: () => opened++, onActions: () {}),
      );

      await tester.tap(find.byType(BookCard));
      expect(opened, 1);
    });

    testWidgets('a grid long press opens the actions', (
      WidgetTester tester,
    ) async {
      int actions = 0;
      int opened = 0;
      await pumpBookApp(
        tester,
        _gridCell(
          testBook(),
          onOpen: () => opened++,
          onActions: () => actions++,
        ),
      );

      await tester.longPress(find.byType(BookCard));
      expect(actions, 1);
      expect(opened, 0);
    });

    testWidgets('the list button opens the actions', (
      WidgetTester tester,
    ) async {
      int actions = 0;
      int opened = 0;
      await pumpBookApp(
        tester,
        _listCard(
          testBook(),
          onOpen: () => opened++,
          onActions: () => actions++,
        ),
      );

      await tester.tap(find.byTooltip('Book actions'));
      expect(actions, 1);
      expect(opened, 0);
    });

    testWidgets('with no onActions there is no button and no long press', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await pumpBookApp(
        tester,
        Column(
          children: <Widget>[
            _listCard(testBook(), onOpen: () {}),
            _gridCell(
              testBook(id: 'book-2', title: 'Emma'),
              onOpen: () {},
            ),
          ],
        ),
      );

      expect(find.byTooltip('Book actions'), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsNothing);
      final SemanticsNode grid = tester.getSemantics(
        find.bySemanticsLabel('Emma by Frank Herbert, 0% read'),
      );
      final SemanticsData data = grid.getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.hasAction(SemanticsAction.longPress), isFalse);
      expect(grid.hintOverrides?.onLongPressHint, isNull);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });
  });

  group('accessibility (R9)', () {
    testWidgets('the open target reads "<title> by <author>, <n>% read"', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await pumpBookApp(
        tester,
        Column(
          children: <Widget>[
            _listCard(testBook(progress: 0.42), onActions: () {}),
            _listCard(
              testBook(id: 'book-2', title: 'Emma', author: ''),
              onActions: () {},
            ),
          ],
        ),
      );

      expect(
        find.bySemanticsLabel('Dune by Frank Herbert, 42% read'),
        findsOneWidget,
      );
      // An unstarted book reads 0%, a missing author reads "Unknown author".
      expect(
        find.bySemanticsLabel('Emma by Unknown author, 0% read'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('the grid exposes the long press as "Book actions"', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await pumpBookApp(
        tester,
        _gridCell(testBook(progress: 0.42), onActions: () {}),
      );

      final SemanticsNode node = tester.getSemantics(
        find.bySemanticsLabel('Dune by Frank Herbert, 42% read'),
      );
      expect(node.hintOverrides?.onLongPressHint, 'Book actions');
      // The visual texts are excluded, so the label is all that's read.
      expect(node.label, 'Dune by Frank Herbert, 42% read');
      handle.dispose();
    });

    testWidgets('the list button is its own node, 48 dp, with a tooltip', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await pumpBookApp(
        tester,
        _listCard(testBook(progress: 0.42), onActions: () {}),
      );

      final SemanticsNode open = tester.getSemantics(
        find.bySemanticsLabel('Dune by Frank Herbert, 42% read'),
      );
      final SemanticsNode button = tester.getSemantics(
        find.byTooltip('Book actions'),
      );
      expect(button.id, isNot(open.id));
      expect(button.tooltip, 'Book actions');

      final Rect icon = tester.getRect(find.byType(IconButton));
      expect(icon.width, greaterThanOrEqualTo(48));
      expect(icon.height, greaterThanOrEqualTo(48));
      // At least 8 dp between the button and the open target.
      final Rect target = tester.getRect(find.byType(InkWell).first);
      expect(icon.left - target.right, greaterThanOrEqualTo(8));
      handle.dispose();
    });

    for (final double scale in <double>[1.0, 2.0]) {
      testWidgets(
        'targets meet the Android and labelled guidelines at ${scale}x',
        (WidgetTester tester) async {
          final SemanticsHandle handle = tester.ensureSemantics();
          await pumpBookApp(
            tester,
            SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  _listCard(testBook(progress: 0.42), onActions: () {}),
                  _gridCell(
                    testBook(id: 'book-2', progress: 0.1),
                    onActions: () {},
                  ),
                ],
              ),
            ),
            textScale: scale,
          );

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          handle.dispose();
        },
      );
    }
  });

  group('emphasis (L11)', () {
    testWidgets('a lead card is one type step and one surface step up', (
      WidgetTester tester,
    ) async {
      await pumpBookApp(
        tester,
        _listCard(
          testBook(),
          emphasis: BookCardEmphasis.lead,
          onActions: () {},
        ),
      );

      final ThemeData theme = Theme.of(tester.element(find.byType(BookCard)));
      expect(
        _fontSize(tester, find.text('Dune').last),
        theme.textTheme.titleLarge!.fontSize,
      );
      expect(
        tester.widget<Card>(find.byType(Card)).color,
        theme.colorScheme.surfaceContainerHigh,
      );
    });

    testWidgets('a standard card carries neither', (WidgetTester tester) async {
      await pumpBookApp(tester, _listCard(testBook(), onActions: () {}));

      final ThemeData theme = Theme.of(tester.element(find.byType(BookCard)));
      expect(
        _fontSize(tester, find.text('Dune').last),
        theme.textTheme.titleMedium!.fontSize,
      );
      expect(tester.widget<Card>(find.byType(Card)).color, isNull);
    });
  });

  group('unbounded height (A1)', () {
    testWidgets('list cards render in a scroll view column', (
      WidgetTester tester,
    ) async {
      await pumpBookApp(
        tester,
        SingleChildScrollView(
          child: Column(
            children: <Widget>[
              _listCard(
                testBook(progress: 0.3),
                emphasis: BookCardEmphasis.lead,
                onActions: () {},
              ),
              _listCard(testBook(id: 'book-2'), onActions: () {}),
              _listCard(testBook(id: 'book-3', progress: 0.9)),
            ],
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(BookCard), findsNWidgets(3));
    });
  });
}
