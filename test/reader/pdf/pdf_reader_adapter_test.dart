import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/reader/pdf/pdf_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:flutter/foundation.dart' show FlutterExceptionHandler;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart'
    show
        PdfDest,
        PdfDestCommand,
        PdfDocument,
        PdfOutlineNode,
        PdfViewerGeneralTapType,
        pdfrxFlutterInitialize;

import 'pdf_fixtures.dart';

/// Records what the adapter asks of the viewer. A jump waits on [jump] when
/// one is set.
class _FakeNavigator implements PdfNavigator {
  final List<String> calls = <String>[];
  Completer<void>? jump;

  @override
  Future<void> goToPage(int page) {
    calls.add('goToPage $page');
    return jump?.future ?? Future<void>.value();
  }

  @override
  Future<void> zoomUpAt(Offset documentPosition) async {
    calls.add('zoomUpAt ${documentPosition.dx},${documentPosition.dy}');
  }
}

Future<List<PdfOutlineNode>> _noOutline() async => const <PdfOutlineNode>[];

PdfOutlineNode _node(
  String title,
  int? page, [
  List<PdfOutlineNode> children = const <PdfOutlineNode>[],
]) {
  return PdfOutlineNode(
    title: title,
    dest: page == null ? null : PdfDest(page, PdfDestCommand.xyz, null),
    children: children,
  );
}

/// An adapter with its own fake navigator, and everything it emitted.
class _Reader {
  factory _Reader({ReadingPosition? initial}) {
    final _FakeNavigator navigator = _FakeNavigator();
    return _Reader._(
      navigator,
      PdfReaderAdapter(
        file: File('book.pdf'),
        initial: initial,
        navigator: navigator,
      ),
    );
  }

  _Reader._(this.navigator, this.adapter) {
    adapter.progress.listen((ReaderProgress p) => emitted.add(p.position));
    adapter.taps.listen(taps.add);
    adapter.loadErrors.listen(errors.add);
  }

  final _FakeNavigator navigator;
  final PdfReaderAdapter adapter;
  final List<ReadingPosition> emitted = <ReadingPosition>[];
  final List<ReaderTap> taps = <ReaderTap>[];
  final List<ReaderLoadError> errors = <ReaderLoadError>[];

  /// The viewer is ready, with [pageCount] pages and an empty outline.
  Future<void> ready({int pageCount = 10}) async {
    adapter.handleViewerReady(pageCount, _noOutline);
    await settle();
  }

  /// Lets the streams deliver.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  List<int?> get pages => emitted.map((ReadingPosition p) => p.page).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pdfPosition', () {
    test('is a page position with its page and page count', () {
      final ReadingPosition p = pdfPosition(4, 10);
      expect(p.kind, ReadingPositionKind.page);
      expect(p.page, 4);
      expect(p.pageCount, 10);
    });

    test('totalProgression is page / pageCount', () {
      expect(pdfPosition(1, 10).totalProgression, 0.1);
      expect(pdfPosition(5, 10).totalProgression, 0.5);
      expect(pdfPosition(10, 10).totalProgression, 1.0);
    });

    test('a one-page book is 1.0', () {
      final ReadingPosition p = pdfPosition(1, 1);
      expect(p.totalProgression, 1.0);
      expect(p.page, 1);
      expect(p.pageCount, 1);
    });

    test('no pages gives no totalProgression', () {
      final ReadingPosition p = pdfPosition(1, 0);
      expect(p.totalProgression, isNull);
      expect(p.page, 1);
      expect(p.pageCount, 0);
      expect(pdfPosition(-2, 0).page, 1);
    });

    test('clamps the page to 1..pageCount', () {
      expect(pdfPosition(0, 5).page, 1);
      expect(pdfPosition(-3, 5).page, 1);
      expect(pdfPosition(9, 5).page, 5);
      expect(pdfPosition(9, 5).totalProgression, 1.0);
      expect(pdfPosition(0, 5).totalProgression, 0.2);
    });
  });

  group('restorePage', () {
    test('a missing position opens at page 1', () {
      expect(restorePage(null, 10), 1);
    });

    test('a saved page is the page', () {
      expect(restorePage(pdfPosition(7, 10), 10), 7);
    });

    test('a page past the end is the last page', () {
      expect(
        restorePage(const ReadingPosition.page(page: 40, pageCount: 40), 10),
        10,
      );
    });

    test('an EPUB position opens at page 1', () {
      expect(
        restorePage(
          const ReadingPosition.epub(href: 'a.xhtml', totalProgression: 0.5),
          10,
        ),
        1,
      );
    });
  });

  group('restore and ready', () {
    test('nothing is emitted and ready is incomplete before the viewer is '
        'ready', () async {
      final _Reader r = _Reader(initial: pdfPosition(7, 10));
      var done = false;
      unawaited(r.adapter.ready.then((_) => done = true));
      r.adapter.handlePageChanged(1);
      r.adapter.handlePageChanged(7);
      await r.settle();
      expect(r.emitted, isEmpty);
      expect(done, isFalse);
    });

    test('initialPageFor is the restore target', () {
      final _Reader r = _Reader(initial: pdfPosition(7, 10));
      expect(r.adapter.initialPageFor(10), 7);
      expect(r.adapter.initialPageFor(5), 5);
      expect(_Reader().adapter.initialPageFor(10), 1);
    });

    test(
      'ready emits one position, the restore target, and completes',
      () async {
        final _Reader r = _Reader(initial: pdfPosition(7, 10));
        var done = false;
        unawaited(r.adapter.ready.then((_) => done = true));
        await r.ready(pageCount: 10);
        expect(done, isTrue);
        expect(r.emitted, hasLength(1));
        expect(r.emitted.single.page, 7);
        expect(r.emitted.single.pageCount, 10);
        expect(r.emitted.single.totalProgression, closeTo(0.7, 1e-9));
      },
    );

    test('with no saved position ready emits page 1', () async {
      final _Reader r = _Reader();
      await r.ready(pageCount: 3);
      expect(r.pages, [1]);
    });

    test(
      'then a page change is emitted, but a repeat and null are not',
      () async {
        final _Reader r = _Reader();
        await r.ready();
        r.adapter.handlePageChanged(5);
        r.adapter.handlePageChanged(5);
        r.adapter.handlePageChanged(null);
        await r.settle();
        expect(r.pages, [1, 5]);
        expect(r.emitted.last.pageCount, 10);
      },
    );

    test('the viewer repeating the restored page emits nothing', () async {
      final _Reader r = _Reader(initial: pdfPosition(7, 10));
      await r.ready();
      r.adapter.handlePageChanged(7);
      await r.settle();
      expect(r.pages, [7]);
    });

    test('a second ready is ignored', () async {
      final _Reader r = _Reader();
      await r.ready();
      await r.ready(pageCount: 20);
      expect(r.emitted, hasLength(1));
    });
  });

  group('goTo', () {
    test('a page change during the jump is not emitted, the target is '
        'once', () async {
      final _Reader r = _Reader();
      await r.ready();
      final Completer<void> jump = Completer<void>();
      r.navigator.jump = jump;
      final Future<void> done = r.adapter.goTo(pdfPosition(8, 10));
      r.adapter.handlePageChanged(2);
      await r.settle();
      expect(r.navigator.calls, ['goToPage 8']);
      expect(r.pages, [1]);
      jump.complete();
      await done;
      r.adapter.handlePageChanged(8);
      await r.settle();
      expect(r.pages, [1, 8]);
    });

    test('before ready it makes no navigator call', () async {
      final _Reader r = _Reader();
      await r.adapter.goTo(pdfPosition(3, 10));
      expect(r.navigator.calls, isEmpty);
    });

    test('an EPUB position does nothing', () async {
      final _Reader r = _Reader();
      await r.ready();
      await r.adapter.goTo(const ReadingPosition.epub(href: 'a.xhtml'));
      await r.settle();
      expect(r.navigator.calls, isEmpty);
      expect(r.pages, [1]);
    });

    test('the page is clamped to the page count', () async {
      final _Reader r = _Reader();
      await r.ready(pageCount: 10);
      await r.adapter.goTo(const ReadingPosition.page(page: 99, pageCount: 99));
      await r.settle();
      expect(r.navigator.calls, ['goToPage 10']);
      expect(r.pages, [1, 10]);
    });

    test('the page already shown is not emitted again', () async {
      final _Reader r = _Reader();
      await r.ready();
      await r.adapter.goTo(pdfPosition(1, 10));
      await r.settle();
      expect(r.pages, [1]);
    });

    test('a jump that throws emits nothing and does not throw', () async {
      final _Reader r = _Reader();
      await r.ready();
      r.navigator.jump = Completer<void>()
        ..completeError(StateError('no viewer'));
      final FlutterExceptionHandler? previous = FlutterError.onError;
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      FlutterError.onError = reported.add;
      try {
        await r.adapter.goTo(pdfPosition(4, 10));
      } finally {
        FlutterError.onError = previous;
      }
      await r.settle();
      expect(reported, hasLength(1));
      expect(r.pages, [1]);
      // The suppression ended: a later page change is emitted.
      r.adapter.handlePageChanged(2);
      await r.settle();
      expect(r.pages, [1, 2]);
    });
  });

  group('next and previous', () {
    test('call goToPage for the page after and before', () async {
      final _Reader r = _Reader(initial: pdfPosition(5, 10));
      await r.ready();
      await r.adapter.next();
      await r.adapter.previous();
      await r.settle();
      expect(r.navigator.calls, ['goToPage 6', 'goToPage 5']);
      expect(r.pages, [5, 6, 5]);
    });

    test('previous on page 1 makes no call', () async {
      final _Reader r = _Reader();
      await r.ready();
      await r.adapter.previous();
      expect(r.navigator.calls, isEmpty);
    });

    test('next on the last page makes no call', () async {
      final _Reader r = _Reader(initial: pdfPosition(10, 10));
      await r.ready();
      await r.adapter.next();
      expect(r.navigator.calls, isEmpty);
    });

    test('before ready they make no call', () async {
      final _Reader r = _Reader();
      await r.adapter.next();
      await r.adapter.previous();
      expect(r.navigator.calls, isEmpty);
    });

    test('they step from the page the viewer reports', () async {
      final _Reader r = _Reader();
      await r.ready();
      r.adapter.handlePageChanged(4);
      await r.adapter.next();
      expect(r.navigator.calls, ['goToPage 5']);
    });
  });

  group('taps', () {
    const Size view = Size(300, 800);

    test('a tap is emitted in 0..1 coordinates and handled', () async {
      final _Reader r = _Reader();
      final bool handled = r.adapter.handleGeneralTap(
        PdfViewerGeneralTapType.tap,
        const Offset(30, 400),
        view,
        const Offset(5, 6),
      );
      await r.settle();
      expect(handled, isTrue);
      expect(r.taps, hasLength(1));
      expect(r.taps.single.x, closeTo(0.1, 1e-9));
      expect(r.taps.single.y, closeTo(0.5, 1e-9));
    });

    test('a tap outside the view is clamped', () async {
      final _Reader r = _Reader();
      r.adapter.handleGeneralTap(
        PdfViewerGeneralTapType.tap,
        const Offset(-10, 900),
        view,
        Offset.zero,
      );
      await r.settle();
      expect(r.taps.single.x, 0);
      expect(r.taps.single.y, 1);
    });

    test(
      'a double tap zooms at the document position and emits no tap',
      () async {
        final _Reader r = _Reader();
        final bool handled = r.adapter.handleGeneralTap(
          PdfViewerGeneralTapType.doubleTap,
          const Offset(30, 400),
          view,
          const Offset(12, 34),
        );
        await r.settle();
        expect(handled, isTrue);
        expect(r.navigator.calls, ['zoomUpAt 12.0,34.0']);
        expect(r.taps, isEmpty);
      },
    );

    test('a long press and a secondary tap are not handled', () async {
      final _Reader r = _Reader();
      for (final PdfViewerGeneralTapType type in <PdfViewerGeneralTapType>[
        PdfViewerGeneralTapType.longPress,
        PdfViewerGeneralTapType.secondaryTap,
      ]) {
        expect(
          r.adapter.handleGeneralTap(
            type,
            const Offset(30, 400),
            view,
            Offset.zero,
          ),
          isFalse,
        );
      }
      await r.settle();
      expect(r.taps, isEmpty);
      expect(r.navigator.calls, isEmpty);
    });

    test('a zero-size view emits nothing', () async {
      final _Reader r = _Reader();
      r.adapter.handleGeneralTap(
        PdfViewerGeneralTapType.tap,
        const Offset(30, 400),
        Size.zero,
        Offset.zero,
      );
      await r.settle();
      expect(r.taps, isEmpty);
    });
  });

  group('contents', () {
    // test/flutter_test_config.dart sets the pdfrx cache folder.
    setUpAll(pdfrxFlutterInitialize);

    test('the real outline of the outlined PDF is the contents', () async {
      final PdfDocument doc = await PdfDocument.openData(outlinedPdf());
      try {
        final List<ContentsEntry> entries = contentsFromOutline(
          await doc.loadOutline(),
          5,
        );
        expect(entries.map((ContentsEntry e) => e.title), [
          'Chapter One',
          'Chapter Two',
          'Chapter Three',
        ]);
        expect(entries.map((ContentsEntry e) => e.target.page), [1, 3, 5]);
        expect(entries.map((ContentsEntry e) => e.target.pageCount), [5, 5, 5]);
        expect(entries[0].children, isEmpty);
        expect(entries[2].children, isEmpty);
        final ContentsEntry two = entries[1];
        expect(two.children.map((ContentsEntry e) => e.title), ['Part A']);
        expect(two.children.single.target.page, 4);
        expect(two.children.single.target.pageCount, 5);
        expect(two.target.kind, ReadingPositionKind.page);
      } finally {
        await doc.dispose();
      }
    });

    test('a PDF with no outline has no contents', () async {
      final PdfDocument doc = await PdfDocument.openData(plainPdf());
      try {
        expect(contentsFromOutline(await doc.loadOutline(), 1), isEmpty);
      } finally {
        await doc.dispose();
      }
    });

    test('titles are trimmed', () {
      final List<ContentsEntry> entries = contentsFromOutline(<PdfOutlineNode>[
        _node('  Intro \n', 2),
      ], 5);
      expect(entries.single.title, 'Intro');
    });

    test('a node with no destination is dropped and its children lifted', () {
      final List<ContentsEntry> entries = contentsFromOutline(<PdfOutlineNode>[
        _node('First', 1),
        _node('Group', null, <PdfOutlineNode>[
          _node('Inner A', 2),
          _node('Inner B', 3, <PdfOutlineNode>[_node('Deep', 4)]),
        ]),
      ], 5);
      expect(entries.map((ContentsEntry e) => e.title), [
        'First',
        'Inner A',
        'Inner B',
      ]);
      expect(entries[2].children.single.title, 'Deep');
      expect(entries[2].children.single.target.page, 4);
    });

    test('a destination past the end is clamped to the last page', () {
      final List<ContentsEntry> entries = contentsFromOutline(<PdfOutlineNode>[
        _node('Far', 99),
      ], 5);
      expect(entries.single.target.page, 5);
    });

    test('the adapter waits for ready, then gives the outline', () async {
      final _Reader r = _Reader();
      var done = false;
      final Future<List<ContentsEntry>> contents = r.adapter.contents()
        ..then((_) => done = true);
      await r.settle();
      expect(done, isFalse);
      r.adapter.handleViewerReady(
        5,
        () async => <PdfOutlineNode>[_node('One', 1), _node('Two', 3)],
      );
      final List<ContentsEntry> entries = await contents;
      expect(entries.map((ContentsEntry e) => e.title), ['One', 'Two']);
      expect(entries.last.target.page, 3);
      expect(entries.last.target.pageCount, 5);
    });

    test('an empty outline gives []', () async {
      final _Reader r = _Reader();
      await r.ready();
      expect(await r.adapter.contents(), isEmpty);
    });

    test('a failed load gives [] and does not hang', () async {
      final _Reader r = _Reader();
      final Future<List<ContentsEntry>> contents = r.adapter.contents();
      r.adapter.handleLoadFailed();
      expect(await contents, isEmpty);
      expect(await r.adapter.contents(), isEmpty);
    });

    test('an outline that throws gives []', () async {
      final _Reader r = _Reader();
      final FlutterExceptionHandler? previous = FlutterError.onError;
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      FlutterError.onError = reported.add;
      try {
        r.adapter.handleViewerReady(
          5,
          () async => throw StateError('bad outline'),
        );
        expect(await r.adapter.contents(), isEmpty);
      } finally {
        FlutterError.onError = previous;
      }
      expect(reported, hasLength(1));
    });

    test('an outline whose loader throws at once gives []', () async {
      final _Reader r = _Reader();
      final FlutterExceptionHandler? previous = FlutterError.onError;
      FlutterError.onError = (_) {};
      try {
        r.adapter.handleViewerReady(5, () => throw StateError('sync'));
        expect(await r.adapter.contents(), isEmpty);
      } finally {
        FlutterError.onError = previous;
      }
    });

    test('contents after dispose gives []', () async {
      final _Reader r = _Reader();
      final Future<List<ContentsEntry>> contents = r.adapter.contents();
      r.adapter.dispose();
      expect(await contents, isEmpty);
    });
  });

  group('the contract members', () {
    test('capabilities are the theme only, and the theme leaves the page', () {
      final ReaderCapabilities c = _Reader().adapter.capabilities;
      expect(c.controls, <ReaderControl>{ReaderControl.theme});
      expect(c.themeCoversPage, isFalse);
    });

    test('there is one extra action, Go to page', () {
      final List<ReaderAction> actions = _Reader().adapter.extraActions;
      expect(actions, hasLength(1));
      expect(actions.single.label, 'Go to page');
      expect(actions.single.icon, isNotNull);
    });

    test('applySettings changes nothing and does not throw', () async {
      final _Reader r = _Reader();
      await r.ready();
      await r.adapter.applySettings(
        ReadingSettings.forBrightness(Brightness.dark),
      );
      await r.settle();
      expect(r.navigator.calls, isEmpty);
      expect(r.pages, [1]);
    });
  });

  group('loadErrors', () {
    test('a failed load emits one error and then nothing more', () async {
      final _Reader r = _Reader();
      r.adapter.handleLoadFailed(StateError('boom'));
      r.adapter.handleLoadFailed();
      r.adapter.handlePageChanged(2);
      r.adapter.handleViewerReady(5, _noOutline);
      await r.settle();
      expect(r.errors, hasLength(1));
      expect(r.errors.single.cause, isA<StateError>());
      expect(r.emitted, isEmpty);
    });

    test('goTo, next and previous do nothing after a failure', () async {
      final _Reader r = _Reader();
      await r.ready();
      r.adapter.handleLoadFailed();
      await r.adapter.goTo(pdfPosition(3, 10));
      await r.adapter.next();
      await r.adapter.previous();
      expect(r.navigator.calls, isEmpty);
    });
  });

  group('dispose', () {
    test('handle calls and navigation afterwards do not throw', () async {
      final _Reader r = _Reader();
      await r.ready();
      r.adapter.dispose();
      r.adapter.dispose();
      r.adapter.handleViewerReady(5, _noOutline);
      r.adapter.handlePageChanged(3);
      r.adapter.handleLoadFailed();
      expect(
        r.adapter.handleGeneralTap(
          PdfViewerGeneralTapType.tap,
          const Offset(1, 1),
          const Size(10, 10),
          Offset.zero,
        ),
        isFalse,
      );
      await r.adapter.goTo(pdfPosition(3, 10));
      await r.adapter.next();
      await r.adapter.previous();
      await r.adapter.applySettings(
        ReadingSettings.forBrightness(Brightness.light),
      );
      expect(r.navigator.calls, isEmpty);
    });

    test(
      'a jump in flight when the adapter is disposed does not throw',
      () async {
        final _Reader r = _Reader();
        await r.ready();
        final Completer<void> jump = Completer<void>();
        r.navigator.jump = jump;
        final Future<void> done = r.adapter.goTo(pdfPosition(4, 10));
        r.adapter.dispose();
        jump.complete();
        await done;
      },
    );
  });

  group('the Go to page dialog', () {
    Future<void> open(
      WidgetTester tester,
      void Function(int?) onResult, {
      int pageCount = 10,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () async => onResult(
                await showGoToPageDialog(
                  context,
                  pageCount: pageCount,
                  currentPage: 3,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('typing 4 and tapping Go returns 4', (
      WidgetTester tester,
    ) async {
      int? result;
      var called = false;
      await open(tester, (int? p) {
        result = p;
        called = true;
      });
      expect(find.text('Go to page'), findsOneWidget);
      expect(find.text('1–10'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '4');
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      expect(called, isTrue);
      expect(result, 4);
      expect(find.text('Go to page'), findsNothing);
    });

    for (final String input in <String>['0', '99', '']) {
      testWidgets('"$input" shows the error and keeps the dialog open', (
        WidgetTester tester,
      ) async {
        var called = false;
        await open(tester, (int? _) => called = true);
        await tester.enterText(find.byType(TextField), input);
        await tester.tap(find.text('Go'));
        await tester.pumpAndSettle();
        expect(find.text('Enter a page from 1 to 10.'), findsOneWidget);
        expect(find.text('Go to page'), findsOneWidget);
        expect(called, isFalse);
      });
    }

    testWidgets('Cancel returns null', (WidgetTester tester) async {
      int? result = -1;
      await open(tester, (int? p) => result = p);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.text('Go to page'), findsNothing);
    });

    testWidgets('the Go to page action opens the dialog and jumps', (
      WidgetTester tester,
    ) async {
      final _Reader r = _Reader();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) {
              r.adapter.handleRendererMounted(context);
              return const SizedBox();
            },
          ),
        ),
      );
      r.adapter.handleViewerReady(10, _noOutline);
      await tester.pump();
      r.adapter.extraActions.single.onSelected();
      await tester.pumpAndSettle();
      expect(find.text('Go to page'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '4');
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      expect(r.navigator.calls, ['goToPage 4']);
      expect(r.pages, [1, 4]);
      expect(r.emitted.last.totalProgression, closeTo(0.4, 1e-9));
    });

    testWidgets('the action does nothing before the viewer is ready', (
      WidgetTester tester,
    ) async {
      final _Reader r = _Reader();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) {
              r.adapter.handleRendererMounted(context);
              return const SizedBox();
            },
          ),
        ),
      );
      r.adapter.extraActions.single.onSelected();
      await tester.pumpAndSettle();
      expect(find.text('Go to page'), findsNothing);
    });

    testWidgets('the action does nothing without a mounted renderer', (
      WidgetTester tester,
    ) async {
      final _Reader r = _Reader();
      // Not r.ready(): its real-time delay never fires under fake async.
      r.adapter.handleViewerReady(10, _noOutline);
      r.adapter.extraActions.single.onSelected();
      await tester.pumpAndSettle();
      expect(find.text('Go to page'), findsNothing);
      expect(r.navigator.calls, isEmpty);
    });
  });
}
