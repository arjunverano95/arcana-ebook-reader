import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/reader/pages/cbz_page_image.dart';
import 'package:arcana_ebook_reader/reader/pages/cbz_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/pdf/pdf_reader_adapter.dart'
    show pdfPosition;
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A 1 x 1 PNG: the smallest page the engine will decode.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

/// An adapter over fake count and read functions, and what it was asked for
/// and emitted. The real ones run on an isolate and never finish under a fake
/// clock.
class _Comic {
  _Comic({
    int pageCount = 5,
    ReadingPosition? initial,
    this.failing = const <int>{},
    this.count,
    this.hold,
  }) {
    adapter = CbzReaderAdapter(
      file: File('comic.cbz'),
      initial: initial,
      pageCount: (File _) => count?.future ?? Future<int>.value(pageCount),
      readPage: (File _, int index) {
        reads.add(index);
        if (failing.contains(index)) {
          return Future<Uint8List>.error(StateError('bad page $index'));
        }
        return hold?.future ?? Future<Uint8List>.value(_png);
      },
    );
    adapter.progress.listen((ReaderProgress p) => emitted.add(p.position));
    adapter.taps.listen(taps.add);
    adapter.ready.then((_) => isReady = true);
  }

  late final CbzReaderAdapter adapter;

  /// The 0-based pages whose read fails.
  final Set<int> failing;

  /// When set, the page count waits on it.
  final Completer<int>? count;

  /// When set, every page read waits on it.
  final Completer<Uint8List>? hold;

  final List<int> reads = <int>[];
  final List<ReadingPosition> emitted = <ReadingPosition>[];
  final List<ReaderTap> taps = <ReaderTap>[];
  bool isReady = false;

  List<int?> get pages => emitted.map((ReadingPosition p) => p.page).toList();
}

/// Pumps the renderer. [gestureInsets], when set, is what the system reports
/// as its gesture bands, as under gesture navigation.
Future<void> _pump(
  WidgetTester tester,
  _Comic comic, {
  EdgeInsets? gestureInsets,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(
        builder: (BuildContext context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(systemGestureInsets: gestureInsets),
          child: Builder(builder: comic.adapter.buildRenderer),
        ),
      ),
    ),
  );
  await _decode(tester);
}

/// The gesture bands of the tests: 20 logical pixels on each side of the
/// 800 x 600 test surface, so x < 20 and x >= 780 are in a band.
const EdgeInsets _bands = EdgeInsets.symmetric(horizontal: 20);

/// A slow finger drag from [from] by [steps] moves of [step] pixels: the pager
/// follows the finger. Lifts at the end and runs the page turn out.
Future<void> _dragSlow(
  WidgetTester tester,
  Offset from,
  double step, {
  int steps = 50,
}) async {
  final TestGesture drag = await tester.startGesture(from);
  for (var i = 0; i < steps; i++) {
    await drag.moveBy(Offset(step, 0));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await drag.up();
  await _turned(tester);
}

/// A short, fast drag from [from], lifted while still moving, so the pager
/// would fling.
Future<void> _dragFast(WidgetTester tester, Offset from, double step) async {
  final TestGesture drag = await tester.startGesture(from);
  for (var i = 0; i < 6; i++) {
    final Duration at = Duration(milliseconds: 5 * (i + 1));
    await drag.moveBy(Offset(step, 0), timeStamp: at);
    await tester.pump(const Duration(milliseconds: 5));
  }
  await drag.up(timeStamp: const Duration(milliseconds: 30));
  await _turned(tester);
}

/// The engine decodes off the fake clock: give it real time, then a frame.
Future<void> _decode(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

/// A finger swipe of [dx] pixels over the pager, as a stream of small moves:
/// one big jump would be claimed by the page viewer before the pager.
Future<void> _swipe(WidgetTester tester, double dx) => tester.timedDragFrom(
  tester.getCenter(find.byType(PageView)),
  Offset(dx, 0),
  const Duration(milliseconds: 400),
);

/// Runs a page turn to its end. A page built meanwhile may still be loading,
/// and its spinner never lets pumpAndSettle finish.
Future<void> _turned(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await _decode(tester);
}

PageView _pageView(WidgetTester tester) =>
    tester.widget<PageView>(find.byType(PageView));

PageController _pager(WidgetTester tester) => _pageView(tester).controller!;

/// The zoom of the page at 0-based [index].
TransformationController _transform(WidgetTester tester, int index) {
  final InteractiveViewer viewer = tester.widget<InteractiveViewer>(
    find.descendant(
      of: find.byKey(ValueKey<int>(index)),
      matching: find.byType(InteractiveViewer),
    ),
  );
  return viewer.transformationController!;
}

/// A double tap at [at], inside the double-tap window.
Future<void> _doubleTap(WidgetTester tester, Offset at) async {
  await tester.tapAt(at);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tapAt(at);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  tearDown(() {
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  group('opening', () {
    testWidgets('shows nothing while the page count loads', (
      WidgetTester tester,
    ) async {
      final Completer<int> count = Completer<int>();
      final _Comic comic = _Comic(count: count);
      await _pump(tester, comic);
      expect(find.byType(PageView), findsNothing);
      expect(comic.reads, isEmpty);

      count.complete(3);
      await tester.pump();
      await _decode(tester);
      expect(find.byType(PageView), findsOneWidget);
      expect(comic.isReady, isTrue);
    });

    testWidgets('opens on the first image and emits it once', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      expect(_pager(tester).page, 0);
      expect(comic.reads, contains(0));
      expect(comic.isReady, isTrue);
      expect(comic.pages, [1]);
      expect(find.byType(Image), findsWidgets);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('opens on the restored page', (WidgetTester tester) async {
      final _Comic comic = _Comic(initial: pdfPosition(3, 5));
      await _pump(tester, comic);
      expect(_pager(tester).page, 2);
      expect(comic.reads, contains(2));
      expect(comic.isReady, isTrue);
      expect(comic.pages, [3]);
      expect(comic.emitted.single.totalProgression, closeTo(0.6, 1e-9));
    });

    testWidgets('a page still loading shows a spinner and holds ready', (
      WidgetTester tester,
    ) async {
      final Completer<Uint8List> hold = Completer<Uint8List>();
      final _Comic comic = _Comic(hold: hold);
      await _pump(tester, comic);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      expect(comic.isReady, isFalse);
      expect(comic.emitted, isEmpty);

      hold.complete(_png);
      await _decode(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(comic.isReady, isTrue);
      expect(comic.pages, [1]);
    });

    testWidgets('a count failure shows nothing and never becomes ready', (
      WidgetTester tester,
    ) async {
      final Completer<int> count = Completer<int>();
      final _Comic comic = _Comic(count: count);
      final List<ReaderLoadError> errors = <ReaderLoadError>[];
      comic.adapter.loadErrors.listen(errors.add);
      await _pump(tester, comic);
      count.completeError(StateError('bad zip'));
      await tester.pump();
      await _decode(tester);
      expect(find.byType(PageView), findsNothing);
      expect(errors, hasLength(1));
      expect(comic.isReady, isFalse);
    });
  });

  group('a page that cannot be shown', () {
    testWidgets('shows a quiet icon and the line, and the book still opens', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic(
        initial: pdfPosition(2, 5),
        failing: const <int>{1},
      );
      await _pump(tester, comic);
      expect(find.text("This page couldn't be shown."), findsOneWidget);
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
      expect(comic.isReady, isTrue);
      expect(comic.pages, [2]);
    });

    testWidgets('takes the reader theme colours once the shell applied one', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic(failing: const <int>{0});
      await _pump(tester, comic);
      await comic.adapter.applySettings(
        const ReadingSettings(theme: ReaderThemeKind.sepia),
      );
      await tester.pump();
      final Text line = tester.widget<Text>(
        find.text("This page couldn't be shown."),
      );
      expect(line.style?.color, const ReaderPalettes().sepia.muted);
    });

    testWidgets('a bad page is a placeholder, and the next one still shows', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic(failing: const <int>{1});
      await _pump(tester, comic);
      await _swipe(tester, -500);
      await _turned(tester);
      await _decode(tester);
      expect(find.text("This page couldn't be shown."), findsOneWidget);
      expect(comic.pages, [1, 2]);
    });
  });

  group('the page image', () {
    testWidgets('is decoded through ResizeImage at the page area in physical '
        'pixels', (WidgetTester tester) async {
      tester.view.devicePixelRatio = 2.75;
      tester.view.physicalSize = const Size(990, 1650);
      addTearDown(tester.view.reset);
      final _Comic comic = _Comic(initial: pdfPosition(2, 5));
      await _pump(tester, comic);

      final Finder shown = find.byType(Image);
      expect(shown, findsWidgets);
      final Image image = tester.widgetList<Image>(shown).firstWhere((Image i) {
        final ImageProvider<Object> p = i.image;
        return p is ResizeImage && (p.imageProvider as CbzPageImage).index == 1;
      });
      final ResizeImage resize = image.image as ResizeImage;
      // 360 x 600 logical pixels.
      expect(resize.width, 990);
      expect(resize.height, 1650);
      expect(resize.policy, ResizeImagePolicy.fit);
      expect(resize.allowUpscaling, isFalse);
      expect(image.fit, BoxFit.contain);
      final CbzPageImage page = resize.imageProvider as CbzPageImage;
      expect(page.file.path, 'comic.cbz');
    });

    testWidgets('rounds a fractional physical size up', (
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 2.625;
      tester.view.physicalSize = const Size(1000, 1700);
      addTearDown(tester.view.reset);
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      final ResizeImage resize =
          tester.widgetList<Image>(find.byType(Image)).first.image
              as ResizeImage;
      // 380.952... x 647.619... logical pixels.
      expect(resize.width, 1000);
      expect(resize.height, 1700);
    });

    test('two providers for one page are one cache key', () {
      Future<Uint8List> read(File _, int _) async => _png;
      final CbzPageImage a = CbzPageImage(
        file: File('a.cbz'),
        index: 2,
        read: read,
      );
      final CbzPageImage same = CbzPageImage(
        file: File('a.cbz'),
        index: 2,
        read: read,
      );
      expect(a, same);
      expect(a.hashCode, same.hashCode);
      expect(a, isNot(CbzPageImage(file: File('a.cbz'), index: 3, read: read)));
      expect(a, isNot(CbzPageImage(file: File('b.cbz'), index: 2, read: read)));
    });
  });

  group('turning pages', () {
    testWidgets('a swipe turns the page and emits it once it settles', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      final TestGesture drag = await tester.startGesture(
        tester.getCenter(find.byType(PageView)),
      );
      for (var i = 0; i < 50; i++) {
        await drag.moveBy(const Offset(-10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Mid-swipe: the pager has moved but nothing is saved.
      expect(_pager(tester).page, greaterThan(0));
      expect(comic.pages, [1]);
      await drag.up();
      await _turned(tester);
      expect(_pager(tester).page, 1);
      expect(comic.pages, [1, 2]);
      expect(comic.emitted.last.pageCount, 5);
      expect(comic.emitted.last.totalProgression, closeTo(0.4, 1e-9));
    });

    testWidgets('a swipe that falls back to the same page emits nothing', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      await _swipe(tester, -60);
      await _turned(tester);
      expect(_pager(tester).page, 0);
      expect(comic.pages, [1]);
    });

    testWidgets('the adapter turns the pager: next, previous and goTo', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      unawaited(comic.adapter.next());
      await _turned(tester);
      expect(_pager(tester).page, 1);
      unawaited(comic.adapter.goTo(pdfPosition(5, 5)));
      await _turned(tester);
      expect(_pager(tester).page, 4);
      unawaited(comic.adapter.next());
      unawaited(comic.adapter.previous());
      await _turned(tester);
      expect(_pager(tester).page, 3);
      await _decode(tester);
      expect(comic.pages, [1, 2, 5, 4]);
    });

    testWidgets('the neighbours are built, so a swipe shows a decoded page', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      expect(_pageView(tester).allowImplicitScrolling, isTrue);
      expect(comic.reads, containsAll(<int>[0, 1]));
    });
  });

  group('zoom', () {
    testWidgets('a page is clamped to 1x..4x', (WidgetTester tester) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      final InteractiveViewer viewer = tester
          .widgetList<InteractiveViewer>(find.byType(InteractiveViewer))
          .first;
      expect(viewer.minScale, 1);
      expect(viewer.maxScale, 4);
    });

    testWidgets('the pager turns at fit and is locked while a page is '
        'zoomed', (WidgetTester tester) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      expect(_pageView(tester).physics, isA<PageScrollPhysics>());

      final TransformationController t = _transform(tester, 0);
      t.value = Matrix4.diagonal3Values(2, 2, 1);
      await tester.pump();
      expect(_pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

      // A drag pans the zoomed page and does not turn it.
      await tester.dragFrom(const Offset(400, 300), const Offset(-100, 0));
      await _turned(tester);
      expect(_pager(tester).page, 0);
      expect(comic.pages, [1]);
      expect(t.value.getTranslation().x, lessThan(0));

      // Back at fit, the pager is free again.
      t.value = Matrix4.identity();
      await tester.pump();
      expect(_pageView(tester).physics, isA<PageScrollPhysics>());
      await _swipe(tester, -500);
      await _turned(tester);
      expect(_pager(tester).page, 1);
      expect(comic.pages, [1, 2]);
    });

    testWidgets('a double tap zooms to 2.5x at the tapped point, and a second '
        'returns to fit', (WidgetTester tester) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      final TransformationController t = _transform(tester, 0);

      await _doubleTap(tester, const Offset(200, 150));
      expect(t.value.getMaxScaleOnAxis(), closeTo(2.5, 1e-6));
      // The tapped point is the middle of the area: 400 - 2.5 * 200 and
      // 300 - 2.5 * 150.
      expect(t.value.getTranslation().x, closeTo(-100, 1e-6));
      expect(t.value.getTranslation().y, closeTo(-75, 1e-6));
      expect(_pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

      await _doubleTap(tester, const Offset(400, 300));
      expect(t.value.getMaxScaleOnAxis(), closeTo(1, 1e-6));
      expect(_pageView(tester).physics, isA<PageScrollPhysics>());
      // A double tap is not a tap.
      expect(comic.taps, isEmpty);
    });

    testWidgets('a double tap near a corner stays inside the page', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      final TransformationController t = _transform(tester, 0);
      await _doubleTap(tester, const Offset(790, 590));
      expect(t.value.getMaxScaleOnAxis(), closeTo(2.5, 1e-6));
      // The most the page can move: (2.5 - 1) * the page area.
      expect(t.value.getTranslation().x, closeTo(-1200, 1e-6));
      expect(t.value.getTranslation().y, closeTo(-900, 1e-6));
    });

    testWidgets('turning a page resets the zoom and unlocks the pager', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      final TransformationController first = _transform(tester, 0);
      await _doubleTap(tester, const Offset(400, 300));
      expect(first.value.getMaxScaleOnAxis(), closeTo(2.5, 1e-6));
      expect(_pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

      // The tap zones and goTo turn a zoomed page.
      unawaited(comic.adapter.next());
      await _turned(tester);
      expect(_pager(tester).page, 1);
      expect(first.value.getMaxScaleOnAxis(), closeTo(1, 1e-6));
      expect(_pageView(tester).physics, isA<PageScrollPhysics>());
      expect(comic.pages, [1, 2]);
    });
  });

  group('taps', () {
    testWidgets('a single tap reaches the adapter in 0..1 coordinates', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      await tester.tapAt(const Offset(100, 300));
      // The double-tap window closes first.
      await tester.pump(const Duration(milliseconds: 400));
      expect(comic.taps, hasLength(1));
      expect(comic.taps.single.x, closeTo(100 / 800, 1e-9));
      expect(comic.taps.single.y, closeTo(0.5, 1e-9));
    });

    testWidgets('a tap in the right third is a right-zone tap', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      await tester.tapAt(const Offset(700, 300));
      await tester.pump(const Duration(milliseconds: 400));
      expect(comic.taps.single.x, greaterThan(2 / 3));
    });
  });

  group('system-gesture bands', () {
    testWidgets('a slow drag starting in the left band does not turn', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic, gestureInsets: _bands);
      final TestGesture drag = await tester.startGesture(const Offset(10, 300));
      for (var i = 0; i < 50; i++) {
        await drag.moveBy(const Offset(-10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Mid-drag the pager has not moved either.
      expect(_pager(tester).page, 0);
      await drag.up();
      await _turned(tester);
      expect(_pager(tester).page, 0);
      expect(comic.pages, [1]);
    });

    testWidgets('a slow drag starting in the right band does not turn', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic(initial: pdfPosition(2, 5));
      await _pump(tester, comic, gestureInsets: _bands);
      await _dragSlow(tester, const Offset(795, 300), -10);
      expect(_pager(tester).page, 1);
      await _dragSlow(tester, const Offset(795, 300), 10);
      expect(_pager(tester).page, 1);
      expect(comic.pages, [2]);
    });

    testWidgets('a fast fling starting in a band does not turn', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic(initial: pdfPosition(2, 5));
      await _pump(tester, comic, gestureInsets: _bands);
      await _dragFast(tester, const Offset(10, 300), -30);
      expect(_pager(tester).page, 1);
      await _dragFast(tester, const Offset(790, 300), 30);
      expect(_pager(tester).page, 1);
      await _dragFast(tester, const Offset(790, 300), -30);
      expect(_pager(tester).page, 1);
      expect(comic.pages, [2]);
    });

    testWidgets('the same fling just outside the band turns', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic, gestureInsets: _bands);
      await _dragFast(tester, const Offset(779, 300), -30);
      expect(_pager(tester).page, 1);
      expect(comic.pages, [1, 2]);
    });

    testWidgets('the same drags just outside the band turn forward and back', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic, gestureInsets: _bands);
      // x = 20 is the first pixel outside the left band, x = 779 the last one
      // outside the right.
      await _dragSlow(tester, const Offset(20, 300), -10);
      expect(_pager(tester).page, 1);
      await _dragSlow(tester, const Offset(779, 300), -10);
      expect(_pager(tester).page, 2);
      await _dragSlow(tester, const Offset(20, 300), 10);
      expect(_pager(tester).page, 1);
      await _dragSlow(tester, const Offset(779, 300), 10);
      expect(_pager(tester).page, 0);
      expect(comic.pages, [1, 2, 3, 2, 1]);
    });

    testWidgets('with insets of 0 a drag from the very edge turns', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic, gestureInsets: EdgeInsets.zero);
      await _dragSlow(tester, const Offset(2, 300), -10);
      expect(_pager(tester).page, 1);
      await _dragSlow(tester, const Offset(798, 300), 10);
      expect(_pager(tester).page, 0);
      expect(comic.pages, [1, 2, 1]);
    });

    testWidgets('a single tap in the band still reaches the adapter', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic, gestureInsets: _bands);
      await tester.tapAt(const Offset(10, 300));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tapAt(const Offset(795, 300));
      await tester.pump(const Duration(milliseconds: 400));
      expect(comic.taps, hasLength(2));
      expect(comic.taps.first.x, closeTo(10 / 800, 1e-9));
      expect(comic.taps.last.x, closeTo(795 / 800, 1e-9));
      expect(_pager(tester).page, 0);
    });

    testWidgets('a double tap in the band still zooms', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic, gestureInsets: _bands);
      final TransformationController t = _transform(tester, 0);
      await _doubleTap(tester, const Offset(10, 300));
      expect(t.value.getMaxScaleOnAxis(), closeTo(2.5, 1e-6));
      expect(comic.taps, isEmpty);
    });

    testWidgets('while zoomed a drag from the band pans and does not turn', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic, gestureInsets: _bands);
      final TransformationController t = _transform(tester, 0);
      t.value = Matrix4.diagonal3Values(2, 2, 1);
      await tester.pump();
      expect(_pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

      // Small moves, so the guard would reach its slop first if it were on.
      final TestGesture drag = await tester.startGesture(const Offset(10, 300));
      for (var i = 0; i < 20; i++) {
        await drag.moveBy(const Offset(-10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      await _turned(tester);
      expect(_pager(tester).page, 0);
      expect(comic.pages, [1]);
      expect(t.value.getTranslation().x, lessThan(0));
    });

    testWidgets('the guard is live: a changed inset moves the band', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic, gestureInsets: _bands);
      await _dragSlow(tester, const Offset(790, 300), -10);
      expect(_pager(tester).page, 0);

      await _pump(tester, comic, gestureInsets: EdgeInsets.zero);
      await _dragSlow(tester, const Offset(790, 300), -10);
      expect(_pager(tester).page, 1);
    });
  });

  group('dispose', () {
    testWidgets('removing the renderer leaves the adapter without a pager', (
      WidgetTester tester,
    ) async {
      final _Comic comic = _Comic();
      await _pump(tester, comic);
      await tester.pumpWidget(const SizedBox());
      await comic.adapter.next();
      await tester.pump();
      expect(comic.pages, [1]);
    });
  });
}
