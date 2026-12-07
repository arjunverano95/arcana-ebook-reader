import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/reader/pages/cbz_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/pdf/pdf_reader_adapter.dart'
    show pdfPosition;
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart' show ReaderThemeKind;
import 'package:flutter/foundation.dart' show FlutterExceptionHandler;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Records what the adapter asks of the pager. A jump waits on [jump] when one
/// is set.
class _FakeNavigator implements CbzNavigator {
  final List<String> calls = <String>[];
  Completer<void>? jump;

  @override
  Future<void> goToPage(int page) {
    calls.add('goToPage $page');
    return jump?.future ?? Future<void>.value();
  }
}

/// An adapter over [pageCount] pages with its own fake navigator, and
/// everything it emitted.
class _Reader {
  _Reader({
    ReadingPosition? initial,
    int pageCount = 10,
    Future<int> Function(File file)? count,
  }) : navigator = _FakeNavigator() {
    adapter = CbzReaderAdapter(
      file: File('comic.cbz'),
      initial: initial,
      pageCount: (File file) {
        counts++;
        return count != null ? count(file) : Future<int>.value(pageCount);
      },
      readPage: (File file, int index) async => Uint8List(0),
      navigator: navigator,
    );
    adapter.progress.listen((ReaderProgress p) => emitted.add(p.position));
    adapter.taps.listen(taps.add);
    adapter.loadErrors.listen(errors.add);
  }

  final _FakeNavigator navigator;
  late final CbzReaderAdapter adapter;
  final List<ReadingPosition> emitted = <ReadingPosition>[];
  final List<ReaderTap> taps = <ReaderTap>[];
  final List<ReaderLoadError> errors = <ReaderLoadError>[];

  /// How many times the adapter asked for the page count.
  int counts = 0;

  /// The count is loaded and the restored page is on screen.
  Future<void> ready() async {
    final int? count = await adapter.loadPageCount();
    adapter.handlePageShown(adapter.initialPageFor(count!));
    await settle();
  }

  /// Lets the streams deliver.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  List<int?> get pages => emitted.map((ReadingPosition p) => p.page).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('load', () {
    test(
      'the page count is asked for once, however often it is loaded',
      () async {
        final _Reader r = _Reader();
        expect(await r.adapter.loadPageCount(), 10);
        expect(await r.adapter.loadPageCount(), 10);
        expect(r.counts, 1);
      },
    );

    test('nothing is emitted and ready is incomplete before the page is '
        'shown', () async {
      final _Reader r = _Reader(initial: pdfPosition(7, 10));
      var done = false;
      unawaited(r.adapter.ready.then((_) => done = true));
      await r.adapter.loadPageCount();
      r.adapter.handleScrollSettled(7);
      r.adapter.handleScrollSettled(2);
      await r.settle();
      expect(r.emitted, isEmpty);
      expect(done, isFalse);
    });

    test('initialPageFor is the restore target', () {
      final _Reader r = _Reader(initial: pdfPosition(7, 10));
      expect(r.adapter.initialPageFor(10), 7);
      expect(r.adapter.initialPageFor(5), 5);
      expect(_Reader().adapter.initialPageFor(10), 1);
      expect(
        _Reader(initial: const ReadingPosition.epub(href: 'a.xhtml')).adapter
            .initialPageFor(10),
        1,
      );
    });

    test('a count failure is a load error, once, and ready never '
        'completes', () async {
      final _Reader r = _Reader(
        count: (File _) => Future<int>.error(StateError('bad zip')),
      );
      var done = false;
      unawaited(r.adapter.ready.then((_) => done = true));
      expect(await r.adapter.loadPageCount(), isNull);
      r.adapter.handlePageShown(1);
      r.adapter.handlePageFailed(1);
      r.adapter.handleScrollSettled(2);
      await r.settle();
      expect(r.errors, hasLength(1));
      expect(r.errors.single.message, 'The comic could not be opened.');
      expect(r.errors.single.cause, isA<StateError>());
      expect(done, isFalse);
      expect(r.emitted, isEmpty);
    });

    test('a comic with no pages is a load error', () async {
      final _Reader r = _Reader(pageCount: 0);
      expect(await r.adapter.loadPageCount(), isNull);
      await r.settle();
      expect(r.errors, hasLength(1));
    });

    test('goTo, next and previous do nothing after a failure', () async {
      final _Reader r = _Reader(
        count: (File _) => Future<int>.error(StateError('bad zip')),
      );
      await r.adapter.loadPageCount();
      await r.adapter.goTo(pdfPosition(3, 10));
      await r.adapter.next();
      await r.adapter.previous();
      expect(r.navigator.calls, isEmpty);
    });
  });

  group('restore and ready', () {
    test(
      'the restored page shown emits one position and completes ready',
      () async {
        final _Reader r = _Reader(initial: pdfPosition(7, 10));
        var done = false;
        unawaited(r.adapter.ready.then((_) => done = true));
        await r.ready();
        expect(done, isTrue);
        expect(r.emitted, hasLength(1));
        final ReadingPosition p = r.emitted.single;
        expect(p.kind, ReadingPositionKind.page);
        expect(p.page, 7);
        expect(p.pageCount, 10);
        expect(p.totalProgression, closeTo(0.7, 1e-9));
      },
    );

    test('with no saved position ready emits page 1', () async {
      final _Reader r = _Reader();
      await r.ready();
      expect(r.pages, [1]);
      expect(r.emitted.single.totalProgression, closeTo(0.1, 1e-9));
    });

    test('a page that failed to decode still completes ready', () async {
      final _Reader r = _Reader(initial: pdfPosition(4, 10));
      var done = false;
      unawaited(r.adapter.ready.then((_) => done = true));
      await r.adapter.loadPageCount();
      r.adapter.handlePageFailed(4);
      await r.settle();
      expect(done, isTrue);
      expect(r.pages, [4]);
      expect(r.errors, isEmpty);
    });

    test(
      'a page other than the restored one does not complete ready',
      () async {
        final _Reader r = _Reader(initial: pdfPosition(4, 10));
        var done = false;
        unawaited(r.adapter.ready.then((_) => done = true));
        await r.adapter.loadPageCount();
        r.adapter.handlePageShown(5);
        r.adapter.handlePageFailed(3);
        await r.settle();
        expect(done, isFalse);
        expect(r.emitted, isEmpty);
      },
    );

    test('a second report of the restored page is ignored', () async {
      final _Reader r = _Reader(initial: pdfPosition(4, 10));
      await r.ready();
      r.adapter.handlePageShown(4);
      r.adapter.handlePageFailed(4);
      await r.settle();
      expect(r.pages, [4]);
    });

    test('a saved page past the end opens on the last page', () async {
      final _Reader r = _Reader(
        initial: const ReadingPosition.page(page: 40, pageCount: 40),
      );
      await r.ready();
      expect(r.pages, [10]);
    });
  });

  group('settled positions', () {
    test('the first, a middle and the last page are page positions with '
        'page / pageCount', () async {
      final _Reader r = _Reader(pageCount: 8);
      await r.ready();
      r.adapter.handleScrollSettled(4);
      r.adapter.handleScrollSettled(8);
      await r.settle();
      expect(r.pages, [1, 4, 8]);
      for (final ReadingPosition p in r.emitted) {
        expect(p.kind, ReadingPositionKind.page);
        expect(p.pageCount, 8);
      }
      expect(r.emitted[0].totalProgression, closeTo(1 / 8, 1e-9));
      expect(r.emitted[1].totalProgression, closeTo(0.5, 1e-9));
      expect(r.emitted[2].totalProgression, 1.0);
    });

    test('a repeat of the same page is not emitted again', () async {
      final _Reader r = _Reader();
      await r.ready();
      r.adapter.handleScrollSettled(5);
      r.adapter.handleScrollSettled(5);
      r.adapter.handleScrollSettled(1);
      await r.settle();
      expect(r.pages, [1, 5, 1]);
    });

    test('a one-page comic is 1.0', () async {
      final _Reader r = _Reader(pageCount: 1);
      await r.ready();
      expect(r.emitted.single.page, 1);
      expect(r.emitted.single.totalProgression, 1.0);
    });
  });

  group('goTo', () {
    test(
      'a settle during the jump is not emitted, the target is once',
      () async {
        final _Reader r = _Reader();
        await r.ready();
        final Completer<void> jump = Completer<void>();
        r.navigator.jump = jump;
        final Future<void> done = r.adapter.goTo(pdfPosition(8, 10));
        r.adapter.handleScrollSettled(2);
        await r.settle();
        expect(r.navigator.calls, ['goToPage 8']);
        expect(r.pages, [1]);
        jump.complete();
        await done;
        // The pager's own report of the target, after the jump, is a repeat.
        r.adapter.handleScrollSettled(8);
        await r.settle();
        expect(r.pages, [1, 8]);
      },
    );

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
      await r.ready();
      await r.adapter.goTo(const ReadingPosition.page(page: 99, pageCount: 99));
      await r.settle();
      expect(r.navigator.calls, ['goToPage 10']);
      expect(r.pages, [1, 10]);
    });

    test('a page below 1 is page 1', () async {
      final _Reader r = _Reader(initial: pdfPosition(5, 10));
      await r.ready();
      await r.adapter.goTo(const ReadingPosition.page(page: -3, pageCount: 10));
      await r.settle();
      expect(r.navigator.calls, ['goToPage 1']);
      expect(r.pages, [5, 1]);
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
        ..completeError(StateError('no pager'));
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
      // The suppression ended: a later settle is emitted.
      r.adapter.handleScrollSettled(2);
      await r.settle();
      expect(r.pages, [1, 2]);
    });

    test('with no pager attached a jump does nothing', () async {
      final CbzReaderAdapter adapter = CbzReaderAdapter(
        file: File('comic.cbz'),
        pageCount: (File _) async => 5,
        readPage: (File _, int _) async => Uint8List(0),
      );
      await adapter.loadPageCount();
      adapter.handlePageShown(1);
      await adapter.next();
      adapter.dispose();
    });

    test('an attached pager is the one driven, until it is detached', () async {
      final _FakeNavigator navigator = _FakeNavigator();
      final CbzReaderAdapter adapter = CbzReaderAdapter(
        file: File('comic.cbz'),
        pageCount: (File _) async => 5,
        readPage: (File _, int _) async => Uint8List(0),
      );
      await adapter.loadPageCount();
      adapter.attachNavigator(navigator);
      adapter.handlePageShown(1);
      await adapter.next();
      expect(navigator.calls, ['goToPage 2']);
      adapter.detachNavigator(navigator);
      await adapter.next();
      expect(navigator.calls, ['goToPage 2']);
      adapter.dispose();
    });

    test('an injected pager is not replaced by an attached one', () async {
      final _Reader r = _Reader();
      final _FakeNavigator other = _FakeNavigator();
      await r.ready();
      r.adapter.attachNavigator(other);
      await r.adapter.next();
      expect(r.navigator.calls, ['goToPage 2']);
      expect(other.calls, isEmpty);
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
      expect(r.pages, [10]);
    });

    test('before ready they make no call', () async {
      final _Reader r = _Reader();
      await r.adapter.loadPageCount();
      await r.adapter.next();
      await r.adapter.previous();
      expect(r.navigator.calls, isEmpty);
    });

    test('they step from the page the pager settled on', () async {
      final _Reader r = _Reader();
      await r.ready();
      r.adapter.handleScrollSettled(4);
      await r.adapter.next();
      expect(r.navigator.calls, ['goToPage 5']);
    });
  });

  group('taps', () {
    const Size area = Size(300, 800);

    test('a tap is emitted in 0..1 coordinates', () async {
      final _Reader r = _Reader();
      r.adapter.handleTap(const Offset(30, 400), area);
      await r.settle();
      expect(r.taps, hasLength(1));
      expect(r.taps.single.x, closeTo(0.1, 1e-9));
      expect(r.taps.single.y, closeTo(0.5, 1e-9));
    });

    test('a tap outside the area is clamped', () async {
      final _Reader r = _Reader();
      r.adapter.handleTap(const Offset(-10, 900), area);
      await r.settle();
      expect(r.taps.single.x, 0);
      expect(r.taps.single.y, 1);
    });

    test('a zero-size area emits nothing', () async {
      final _Reader r = _Reader();
      r.adapter.handleTap(const Offset(30, 400), Size.zero);
      await r.settle();
      expect(r.taps, isEmpty);
    });
  });

  group('the contract members', () {
    test('capabilities are the theme only, and the theme leaves the page', () {
      final ReaderCapabilities c = _Reader().adapter.capabilities;
      expect(c.controls, <ReaderControl>{ReaderControl.theme});
      expect(c.themeCoversPage, isFalse);
    });

    test('there are no extra actions', () {
      expect(_Reader().adapter.extraActions, isEmpty);
    });

    test('a comic has no contents, before and after it is ready', () async {
      final _Reader r = _Reader();
      expect(await r.adapter.contents(), isEmpty);
      await r.ready();
      expect(await r.adapter.contents(), isEmpty);
    });

    test('applySettings changes nothing on the pager', () async {
      final _Reader r = _Reader();
      await r.ready();
      await r.adapter.applySettings(
        ReadingSettings.forBrightness(Brightness.dark),
      );
      await r.settle();
      expect(r.navigator.calls, isEmpty);
      expect(r.pages, [1]);
      expect(r.adapter.capabilities.controls, <ReaderControl>{
        ReaderControl.theme,
      });
      // The reader theme is kept for the placeholder around a page.
      expect(r.adapter.readerTheme.value, ReaderThemeKind.dark);
    });

    test('imageFor is the page at the 0-based index', () {
      final CbzReaderAdapter adapter = _Reader().adapter;
      expect(adapter.imageFor(1).index, 0);
      expect(adapter.imageFor(7).index, 6);
      expect(adapter.imageFor(7).file.path, 'comic.cbz');
      expect(adapter.imageFor(7), adapter.imageFor(7));
      expect(adapter.imageFor(7), isNot(adapter.imageFor(8)));
    });
  });

  group('dispose', () {
    test('handle calls and navigation afterwards do not throw', () async {
      final _Reader r = _Reader();
      await r.ready();
      r.adapter.dispose();
      r.adapter.dispose();
      r.adapter.handlePageShown(1);
      r.adapter.handlePageFailed(1);
      r.adapter.handleScrollSettled(3);
      r.adapter.handleLoadFailed();
      r.adapter.handleTap(const Offset(1, 1), const Size(10, 10));
      await r.adapter.goTo(pdfPosition(3, 10));
      await r.adapter.next();
      await r.adapter.previous();
      await r.adapter.applySettings(
        ReadingSettings.forBrightness(Brightness.light),
      );
      expect(await r.adapter.loadPageCount(), 10);
      expect(r.navigator.calls, isEmpty);
      expect(r.errors, isEmpty);
    });

    test('a load that finishes after dispose does nothing', () async {
      final Completer<int> count = Completer<int>();
      final _Reader r = _Reader(count: (File _) => count.future);
      final Future<int?> loading = r.adapter.loadPageCount();
      r.adapter.dispose();
      count.complete(5);
      expect(await loading, isNull);
      r.adapter.handlePageShown(1);
      expect(r.emitted, isEmpty);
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
}
