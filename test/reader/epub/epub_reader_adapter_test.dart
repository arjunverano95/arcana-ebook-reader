import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/reader/epub/epub_reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/epub/epub_reader_screen.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/position_saver.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/foundation.dart' show FlutterExceptionHandler;
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _ch1 = 'Text/ch1.xhtml';
const String _ch2 = 'Text/ch2.xhtml';
const String _ch3 = 'Text/ch3.xhtml';
const String _savedCfi = 'epubcfi(/6/6!/4/2/30:0)';

/// Records what the adapter asks of the viewer, in one ordered list.
class _FakeNavigator implements EpubNavigator {
  final List<String> calls = <String>[];
  final List<EpubTheme> themes = <EpubTheme>[];

  /// Thrown by [updateTheme] and [relayout] when set.
  Object? themeError;
  Object? relayoutError;

  /// When set, [relayout] doesn't finish until it completes.
  Completer<void>? relayoutGate;

  /// Makes [clearSelection] throw, as the viewer does before it has loaded.
  bool clearThrows = false;

  /// What [textBetween] gives: text by default, so a re-anchor's check finds
  /// the anchor on the page and steps nothing.
  String? between = 'Alice was beginning';

  /// Thrown by [textBetween] when set.
  Object? betweenError;

  @override
  void display(String target) => calls.add('display $target');

  @override
  void next() => calls.add('next');

  @override
  void previous() => calls.add('previous');

  @override
  void toProgressPercentage(double progress) => calls.add('progress $progress');

  @override
  void clearSelection() {
    calls.add('clearSelection');
    if (clearThrows) throw StateError('the viewer isn\'t loaded');
  }

  @override
  Future<void> updateTheme(EpubTheme theme) async {
    calls.add('theme');
    themes.add(theme);
    final Object? error = themeError;
    if (error != null) throw error;
  }

  @override
  Future<void> relayout() async {
    calls.add('relayout');
    final Completer<void>? gate = relayoutGate;
    if (gate != null) await gate.future;
    final Object? error = relayoutError;
    if (error != null) throw error;
  }

  @override
  Future<void> rerender() async => calls.add('rerender');

  @override
  Future<String?> textBetween(String startCfi, String endCfi) async {
    calls.add('text $startCfi $endCfi');
    final Object? error = betweenError;
    if (error != null) throw error;
    return between;
  }
}

/// A page the viewer reports. [ready] is `locationsReady`.
EpubLocation _loc({
  String cfi = 'epubcfi(/6/6!/4/2/1:0)',
  String? href = _ch2,
  int? page = 1,
  int? pages = 9,
  double progress = 0.4,
  bool ready = true,
}) {
  return EpubLocation(
    startCfi: cfi,
    endCfi: '$cfi-end',
    progress: progress,
    chapterPage: page,
    chapterTotalPages: pages,
    href: href,
    locationsReady: ready,
  );
}

EpubChapter _chapter(
  String title,
  String href, [
  List<EpubChapter> subitems = const <EpubChapter>[],
]) {
  return EpubChapter(title: title, href: href, id: href, subitems: subitems);
}

/// An adapter with its own fake navigator, and everything it emitted.
class _Reader {
  factory _Reader(ReadingPosition? initial, {DateTime Function()? now}) {
    final _FakeNavigator navigator = _FakeNavigator();
    return _Reader._(
      navigator,
      EpubReaderAdapter(
        file: File('book.epub'),
        initial: initial,
        navigator: navigator,
        now: now ?? DateTime.now,
      ),
    );
  }

  _Reader._(this.navigator, this.adapter) {
    adapter.progress.listen(emitted.add);
    adapter.taps.listen(taps.add);
    adapter.loadErrors.listen(errors.add);
    adapter.ready.then((_) => ready = true);
  }

  final _FakeNavigator navigator;
  final EpubReaderAdapter adapter;
  final List<ReaderProgress> emitted = <ReaderProgress>[];
  final List<ReaderTap> taps = <ReaderTap>[];
  final List<ReaderLoadError> errors = <ReaderLoadError>[];
  bool ready = false;

  List<String> get calls => navigator.calls;
}

/// Opens [initial] the way the renderer does: mounted, then loaded.
_Reader _open(
  ReadingPosition? initial, {
  DateTime Function()? now,
  bool locations = true,
}) {
  final _Reader reader = _Reader(initial, now: now);
  reader.adapter.handleRendererMounted();
  reader.adapter.handleEpubLoaded();
  if (locations) reader.adapter.handleLocationLoaded();
  return reader;
}

/// A reader settled at the start of chapter 2, its locations loaded.
Future<_Reader> _settledReader(WidgetTester tester) async {
  final _Reader reader = _open(null);
  reader.adapter.handleRelocated(_loc(page: 1, progress: 0.1));
  await tester.pump();
  expect(reader.ready, isTrue);
  reader.emitted.clear();
  return reader;
}

Future<void> _close(WidgetTester tester, _Reader reader) async {
  reader.adapter.dispose();
  await tester.pump();
}

const String _cfiA = 'epubcfi(/6/6!/4/2/10:0)';

/// Opens [initial] the way the shell and the renderer do: the settings are
/// applied, the renderer is laid out at [width] and mounted, then the book
/// loads.
Future<_Reader> _openWith(
  WidgetTester tester,
  ReadingSettings settings, {
  ReadingPosition? initial,
  double width = 0,
}) async {
  final _Reader reader = _Reader(initial);
  await reader.adapter.applySettings(settings);
  reader.adapter.handlePageWidth(width);
  reader.adapter.handleRendererMounted();
  reader.adapter.handleEpubLoaded();
  reader.adapter.handleLocationLoaded();
  await tester.pump();
  return reader;
}

/// A new book opened with [settings] and settled at [_cfiA] in chapter 2.
/// The open's calls and the emitted position are cleared.
Future<_Reader> _settledWith(
  WidgetTester tester,
  ReadingSettings settings, {
  double width = 0,
}) async {
  final _Reader reader = await _openWith(tester, settings, width: width);
  reader.adapter.handleRelocated(_loc(cfi: _cfiA, page: 1, progress: 0.1));
  await tester.pump();
  expect(reader.ready, isTrue);
  expect(reader.calls, <String>['theme', 'relayout']);
  reader.navigator.calls.clear();
  reader.navigator.themes.clear();
  reader.emitted.clear();
  return reader;
}

/// The CSS declarations [theme] carries for [selector].
Map<String, dynamic> _rule(EpubTheme theme, String selector) =>
    theme.customCss![selector] as Map<String, dynamic>;

void main() {
  group('planRestore', () {
    test('a cfi opens at the cfi, and keeps the href and progression', () {
      final RestorePlan plan = planRestore(
        const ReadingPosition.epub(
          cfi: _savedCfi,
          href: _ch2,
          progression: 0.5,
          totalProgression: 0.4,
        ),
      );
      expect(plan.kind, RestoreKind.cfi);
      expect(plan.initialTarget, _savedCfi);
      expect(plan.href, _ch2);
      expect(plan.progression, 0.5);
    });

    test('an href alone opens at the href', () {
      final RestorePlan plan = planRestore(
        const ReadingPosition.epub(href: _ch2, progression: 0.5),
      );
      expect(plan.kind, RestoreKind.href);
      expect(plan.initialTarget, _ch2);
      expect(plan.progression, 0.5);
    });

    test('a fraction of the book alone opens at the start', () {
      final RestorePlan plan = planRestore(
        const ReadingPosition.epub(totalProgression: 0.4),
      );
      expect(plan.kind, RestoreKind.progress);
      expect(plan.initialTarget, isNull);
      expect(plan.totalProgression, 0.4);
    });

    test('null, and an old {progress} row, open at the start', () {
      expect(planRestore(null).kind, RestoreKind.start);
      expect(planRestore(null).initialTarget, isNull);
      final ReadingPosition? legacy = ReadingPosition.decode(
        '{"progress":0.4}',
      );
      expect(legacy, isNull);
      expect(planRestore(legacy).kind, RestoreKind.start);
    });

    test('a page position opens at the start', () {
      expect(
        planRestore(const ReadingPosition.page(page: 3, pageCount: 10)).kind,
        RestoreKind.start,
      );
    });
  });

  group('chapterProgression', () {
    test('is (page - 1) / (pages - 1)', () {
      expect(chapterProgression(1, 9), 0);
      expect(chapterProgression(5, 9), 0.5);
      expect(chapterProgression(9, 9), 1);
      expect(chapterProgression(4, 10), closeTo(1 / 3, 1e-9));
    });

    test('is 0 for a chapter of one page or none', () {
      expect(chapterProgression(1, 1), 0);
      expect(chapterProgression(1, 0), 0);
    });

    test('is null when the page or the count is unknown', () {
      expect(chapterProgression(null, 9), isNull);
      expect(chapterProgression(3, null), isNull);
    });
  });

  group('restore', () {
    testWidgets('path 1: opens at the cfi, and settles on its page', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(
          cfi: _savedCfi,
          href: _ch2,
          progression: 0.5,
          totalProgression: 0.4,
        ),
      );
      expect(reader.adapter.initialTarget, _savedCfi);
      await tester.pump();
      expect(reader.ready, isFalse);
      expect(reader.emitted, isEmpty);

      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, isEmpty, reason: 'no fallback, no steps');
      expect(reader.emitted, hasLength(1));
      expect(
        reader.emitted.single.position,
        const ReadingPosition.epub(
          cfi: _savedCfi,
          href: _ch2,
          progression: 0.5,
          totalProgression: 0.4,
        ),
      );

      await _close(tester, reader);
    });

    testWidgets('path 2: an href steps one page at a time to the saved page, '
        'and emits only that page', (WidgetTester tester) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(href: _ch2, progression: 0.5),
      );
      expect(reader.adapter.initialTarget, _ch2);

      // 9 pages: round(0.5 * 8) = 4 steps, to page 5.
      reader.adapter.handleRelocated(_loc(page: 1));
      expect(reader.calls, <String>['next']);
      for (int page = 2; page <= 4; page++) {
        reader.adapter.handleRelocated(_loc(page: page));
        expect(reader.calls, List<String>.filled(page, 'next'));
      }
      await tester.pump();
      expect(reader.ready, isFalse);
      expect(reader.emitted, isEmpty, reason: 'the steps never reach a save');

      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(p5)', page: 5));
      await tester.pump();

      expect(reader.calls, List<String>.filled(4, 'next'));
      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.cfi, 'epubcfi(p5)');
      expect(reader.emitted.single.position.progression, 0.5);

      await _close(tester, reader);
    });

    testWidgets('path 2: a repeated report of the page before a step doesn\'t '
        'step again', (WidgetTester tester) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(href: _ch2, progression: 0.25),
      );
      // 9 pages: round(0.25 * 8) = 2 steps, to page 3.
      reader.adapter.handleRelocated(_loc(page: 1));
      reader.adapter.handleRelocated(_loc(page: 1));
      expect(reader.calls, <String>['next']);
      reader.adapter.handleRelocated(_loc(page: 2));
      expect(reader.calls, <String>['next', 'next']);
      reader.adapter.handleRelocated(_loc(page: 3));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.progression, 0.25);

      await _close(tester, reader);
    });

    testWidgets('path 2: the steps are capped at the chapter\'s last page', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(href: _ch2, progression: 1),
      );
      reader.adapter.handleRelocated(_loc(page: 1, pages: 3));
      reader.adapter.handleRelocated(_loc(page: 2, pages: 3));
      reader.adapter.handleRelocated(_loc(page: 3, pages: 3));
      await tester.pump();

      expect(reader.calls, <String>['next', 'next']);
      expect(reader.ready, isTrue);

      await _close(tester, reader);
    });

    testWidgets('path 2: with no progression it settles at the chapter start, '
        'and a page from another chapter is not the target', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(const ReadingPosition.epub(href: _ch2));
      reader.adapter.handleRelocated(_loc(href: _ch1, page: 4));
      await tester.pump();
      expect(reader.ready, isFalse);

      reader.adapter.handleRelocated(_loc(page: 1));
      await tester.pump();

      expect(reader.calls, isEmpty);
      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.href, _ch2);

      await _close(tester, reader);
    });

    testWidgets('path 3: a fraction of the book jumps once the locations are '
        'loaded and the page has been reported with them', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(totalProgression: 0.4),
        locations: false,
      );
      expect(reader.adapter.initialTarget, isNull);

      reader.adapter.handleRelocated(
        _loc(href: _ch1, progress: 0, ready: false),
      );
      reader.adapter.handleLocationLoaded();
      expect(reader.calls, isEmpty, reason: 'the re-sent page comes first');

      // epub.js re-sends the page once the locations exist.
      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      expect(reader.calls, <String>['progress 0.4']);
      await tester.pump();
      expect(reader.ready, isFalse);
      expect(reader.emitted, isEmpty);

      reader.adapter.handleRelocated(_loc(href: _ch3, progress: 0.4));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.totalProgression, 0.4);
      expect(reader.emitted.single.position.href, _ch3);

      await _close(tester, reader);
    });

    testWidgets('path 3: when the re-sent page comes before the locations, '
        'the jump waits for the next report', (WidgetTester tester) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(totalProgression: 0.4),
        locations: false,
      );
      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      reader.adapter.handleLocationLoaded();
      expect(reader.calls, isEmpty);

      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      expect(reader.calls, <String>['progress 0.4']);

      await _close(tester, reader);
    });

    testWidgets('path 4: no position opens at the start and settles on the '
        'first page', (WidgetTester tester) async {
      final _Reader reader = _open(null);
      expect(reader.adapter.initialTarget, isNull);
      await tester.pump();
      expect(reader.ready, isFalse);

      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      await tester.pump();

      expect(reader.calls, isEmpty);
      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.href, _ch1);

      await _close(tester, reader);
    });

    testWidgets('a page reported before the locations settles the restore '
        'but emits nothing; its re-send is emitted', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2),
        locations: false,
      );
      reader.adapter.handleRelocated(
        _loc(cfi: _savedCfi, progress: 0, ready: false),
      );
      await tester.pump();
      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty);

      reader.adapter.handleLocationLoaded();
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, progress: 0.4));
      await tester.pump();

      expect(reader.emitted.single.position.totalProgression, 0.4);

      await _close(tester, reader);
    });
  });

  group('stale cfi', () {
    testWidgets('a display error on the cfi falls back to the href, which '
        'completes ready and saves nothing until the reader acts', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2),
      );
      reader.adapter.handleDisplayError();
      expect(reader.calls, <String>['display $_ch2']);
      await tester.pump();
      expect(reader.ready, isFalse);

      reader.adapter.handleRelocated(_loc(page: 1));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty, reason: 'the saved place is kept');

      await reader.adapter.next();
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(p2)', page: 2));
      await tester.pump();

      expect(reader.emitted.single.position.href, _ch2);

      await _close(tester, reader);
    });

    testWidgets('a first page in another chapter falls back to the href and '
        'its page, and emits nothing on the way, nor there until the reader '
        'acts', (WidgetTester tester) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2, progression: 1),
      );
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, href: _ch3));
      expect(reader.calls, <String>['display $_ch2']);

      // A late report from the wrong page is ignored.
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, href: _ch3));
      reader.adapter.handleRelocated(_loc(page: 1, pages: 2));
      expect(reader.calls, <String>['display $_ch2', 'next']);
      await tester.pump();
      expect(reader.emitted, isEmpty);
      expect(reader.ready, isFalse);

      reader.adapter.handleRelocated(_loc(page: 2, pages: 2));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty, reason: 'the saved place is kept');

      // A touch, then the viewer reports the page again.
      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleRelocated(_loc(page: 2, pages: 2));
      await tester.pump();

      expect(reader.emitted.single.position.href, _ch2);
      expect(reader.emitted.single.position.progression, 1);

      await _close(tester, reader);
    });

    testWidgets('chapters compare without the fragment', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: '$_ch2#part'),
      );
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi));
      await tester.pump();

      expect(reader.calls, isEmpty);
      expect(reader.ready, isTrue);

      await _close(tester, reader);
    });

    testWidgets('it falls back to the href only once, then to the start', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2),
      );
      reader.adapter.handleDisplayError();
      reader.adapter.handleDisplayError();

      expect(reader.calls, <String>['display $_ch2', 'display 0']);

      reader.adapter.handleRelocated(_loc(href: _ch1));
      await tester.pump();
      expect(reader.ready, isTrue);

      await _close(tester, reader);
    });

    testWidgets('with no href a display error falls back to the start, which '
        'is never saved as the place', (WidgetTester tester) async {
      final _Reader reader = _open(const ReadingPosition.epub(cfi: _savedCfi));
      reader.adapter.handleDisplayError();
      expect(reader.calls, <String>['display 0']);

      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty, reason: 'no 0% over the saved place');

      await reader.adapter.next();
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(p2)', href: _ch1, page: 2, progress: 0.01),
      );
      await tester.pump();

      expect(reader.emitted.single.position.href, _ch1);

      await _close(tester, reader);
    });

    testWidgets('a display error on the href falls back to the start', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(href: _ch2, progression: 0.5),
      );
      reader.adapter.handleDisplayError();
      expect(reader.calls, <String>['display 0']);

      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['display 0'], reason: 'no page steps');

      await _close(tester, reader);
    });

    testWidgets('when the start can\'t be shown either, it is a load error', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(null);
      reader.adapter.handleDisplayError();
      expect(reader.calls, <String>['display 0']);
      reader.adapter.handleDisplayError();
      await tester.pump();

      expect(reader.errors, hasLength(1));
      expect(reader.calls, <String>['display 0']);

      await _close(tester, reader);
    });
  });

  group('restore probe', () {
    // The saved cfi is the line break before a page's first word, so display
    // puts it at the end of the page before: the first page shown is not the
    // saved page, and the next one is.
    const String before = 'epubcfi(/6/6!/4/2/28:0)';
    const String saved = _savedCfi;
    const ReadingPosition position = ReadingPosition.epub(
      cfi: saved,
      href: _ch2,
      progression: 3 / 9,
      totalProgression: 0.4,
    );

    testWidgets('a cfi at a page-ending line break shows the page before: '
        'it steps one page on and settles on the saved page', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(position);

      reader.adapter.handleRelocated(_loc(cfi: before, page: 3, pages: 10));
      await tester.pump();
      expect(reader.emitted, isEmpty);
      expect(reader.ready, isFalse);
      expect(reader.calls, <String>['next']);

      reader.adapter.handleRelocated(
        _loc(cfi: saved, page: 4, pages: 10, progress: 0.4),
      );
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['next']);
      expect(reader.emitted, hasLength(1));
      expect(reader.emitted.single.position.cfi, saved);
      expect(reader.emitted.single.position.href, _ch2);
      expect(
        reader.emitted.single.position.progression,
        chapterProgression(4, 10),
      );

      await _close(tester, reader);
    });

    testWidgets('a position saved before the href was kept probes the same', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(const ReadingPosition.epub(cfi: saved));

      reader.adapter.handleRelocated(_loc(cfi: before, page: 3, pages: 10));
      expect(reader.calls, <String>['next']);
      reader.adapter.handleRelocated(_loc(cfi: saved, page: 4, pages: 10));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.cfi, saved);

      await _close(tester, reader);
    });

    testWidgets('a first page that starts at the cfi settles at once', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(position);

      reader.adapter.handleRelocated(_loc(cfi: saved, page: 4, pages: 10));
      await tester.pump();

      expect(reader.calls, isEmpty);
      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.cfi, saved);

      await _close(tester, reader);
    });

    testWidgets('when the next page isn\'t the saved one the layout has '
        'changed: it steps back, and emits only the final page', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(position);

      reader.adapter.handleRelocated(_loc(cfi: before, page: 3, pages: 10));
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(/6/6!/4/2/40:0)', page: 4, pages: 10),
      );
      await tester.pump();
      expect(reader.calls, <String>['next', 'previous']);
      expect(reader.ready, isFalse);
      expect(reader.emitted, isEmpty);

      reader.adapter.handleRelocated(_loc(cfi: before, page: 3, pages: 10));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['next', 'previous']);
      expect(reader.emitted, hasLength(1));
      expect(reader.emitted.single.position.cfi, before);

      await _close(tester, reader);
    });

    testWidgets('a repeat of a page the probe left doesn\'t turn the page '
        'again', (WidgetTester tester) async {
      final _Reader reader = _open(position);

      reader.adapter.handleRelocated(_loc(cfi: before, page: 3, pages: 10));
      reader.adapter.handleRelocated(_loc(cfi: before, page: 3, pages: 10));
      expect(reader.calls, <String>['next']);

      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(/6/6!/4/2/40:0)', page: 4, pages: 10),
      );
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(/6/6!/4/2/40:0)', page: 4, pages: 10),
      );
      expect(reader.calls, <String>['next', 'previous']);
      await tester.pump();
      expect(reader.ready, isFalse);

      await _close(tester, reader);
    });

    testWidgets('a first page that is the last of its chapter settles there', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(position);

      reader.adapter.handleRelocated(_loc(cfi: before, page: 10, pages: 10));
      await tester.pump();

      expect(reader.calls, isEmpty);
      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.cfi, before);

      await _close(tester, reader);
    });

    testWidgets('a display error during the probe settles on the page '
        'shown, and saves it only once the reader acts', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(position);

      reader.adapter.handleRelocated(_loc(cfi: before, page: 3, pages: 10));
      reader.adapter.handleDisplayError();
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['next']);
      expect(reader.emitted, isEmpty, reason: 'it may not be the saved page');

      // A touch, then the viewer reports the page shown again.
      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleRelocated(_loc(cfi: before, page: 3, pages: 10));
      await tester.pump();

      expect(reader.emitted.single.position.cfi, before);

      await _close(tester, reader);
    });

    testWidgets('a goTo to a cfi never probes', (WidgetTester tester) async {
      final _Reader reader = await _settledReader(tester);

      await reader.adapter.goTo(
        const ReadingPosition.epub(cfi: 'epubcfi(mark)', href: _ch3),
      );
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(elsewhere)', href: _ch3, page: 2, pages: 5),
      );
      await tester.pump();

      expect(reader.calls, <String>['display epubcfi(mark)']);
      expect(reader.emitted.single.position.cfi, 'epubcfi(elsewhere)');

      await _close(tester, reader);
    });
  });

  group('restore timeout', () {
    testWidgets('with nothing on screen after 10 s it settles, then shows the '
        'href, not the start, and saves nothing', (WidgetTester tester) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2),
      );
      await tester.pump(const Duration(milliseconds: 9900));
      expect(reader.ready, isFalse);
      expect(reader.calls, isEmpty);

      await tester.pump(const Duration(milliseconds: 200));

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['display $_ch2']);
      expect(reader.emitted, isEmpty);

      // The href's page comes after the spinner: it isn't the saved place.
      reader.adapter.handleRelocated(_loc(page: 1));
      await tester.pump();
      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('toph\'s case: a cfi in a spine item that doesn\'t exist, '
        'which never relocates, settles at 10 s and opens at the href', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(
          cfi: 'epubcfi(/6/998!/4/2/1:0)',
          href: 'h-2',
          progression: 0,
        ),
      );
      await tester.pump(const Duration(seconds: 11));

      expect(reader.calls, <String>['display h-2']);
      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty);

      reader.adapter.handleRelocated(_loc(href: 'h-2', page: 1));
      await tester.pump();

      expect(reader.calls, <String>['display h-2'], reason: 'no display 0');
      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('when the href shown after the timeout never relocates '
        'either, nothing more is shown, and there is no load error', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2, progression: 0),
      );
      await tester.pump(const Duration(seconds: 11));
      expect(reader.ready, isTrue);
      await tester.pump(const Duration(seconds: 10));

      expect(reader.calls, <String>['display $_ch2'], reason: 'no display 0');
      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('a stale page then an href that never relocates settles on '
        'the stale page at 10 s, not the start, and saves nothing', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2, progression: 0),
      );
      // The cfi shows a page outside the saved href: stale, so the href is shown.
      reader.adapter.handleRelocated(_loc(href: _ch3, page: 1));
      await tester.pump();
      expect(reader.calls, <String>['display $_ch2']);
      expect(reader.ready, isFalse);

      // The href never relocates: the stale page is settled on. Settling with
      // nothing would show the href again.
      await tester.pump(const Duration(seconds: 11));
      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['display $_ch2']);
      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      // The href's page, late: still not the saved place.
      reader.adapter.handleRelocated(_loc(page: 1));
      await tester.pump();

      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('the device case: the first page is in chapter 1 and '
        'chapter 2 never reports; ready at 10 s on that page, never 0%, and '
        'nothing saved until the reader acts', (WidgetTester tester) async {
      // toph's TC4 NEW-A: the Alice page after 9 turns, saved at 10%.
      const String cfi = 'epubcfi(/6/8!/4/2[pgepubid00004]/16/1:227)';
      final _Reader reader = _open(
        const ReadingPosition.epub(
          cfi: cfi,
          href: _ch2,
          progression: 0.25,
          totalProgression: 0.1,
        ),
      );
      // The chapter before reports first: stale, so the href is shown.
      reader.adapter.handleRelocated(
        _loc(
          cfi: 'epubcfi(/6/6!/4/2/40/1:0)',
          href: _ch1,
          page: 5,
          pages: 5,
          progress: 0.08,
        ),
      );
      await tester.pump();
      expect(reader.calls, <String>['display $_ch2']);

      await tester.pump(const Duration(milliseconds: 9900));
      expect(reader.ready, isFalse);

      await tester.pump(const Duration(milliseconds: 200));

      expect(reader.ready, isTrue);
      // Settled on the chapter 1 page: nothing more is shown.
      expect(reader.calls, <String>['display $_ch2']);
      expect(reader.calls, isNot(contains('display 0')));
      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      await reader.adapter.next();
      reader.adapter.handleRelocated(
        _loc(
          cfi: 'epubcfi(/6/8!/4/2[pgepubid00004]/2/1:0)',
          page: 1,
          pages: 5,
          progress: 0.08,
        ),
      );
      await tester.pump();

      expect(reader.calls, <String>['display $_ch2', 'next']);
      expect(reader.emitted, hasLength(1));
      expect(reader.emitted.single.position.href, _ch2);

      await _close(tester, reader);
    });

    final Map<String, Future<void> Function(EpubReaderAdapter)> acts =
        <String, Future<void> Function(EpubReaderAdapter)>{
          'a touch down': (EpubReaderAdapter adapter) async {
            adapter.handleTouchDown(0.5, 0.5);
          },
          'next': (EpubReaderAdapter adapter) => adapter.next(),
          'previous': (EpubReaderAdapter adapter) => adapter.previous(),
          'a goTo': (EpubReaderAdapter adapter) => adapter.goTo(
            const ReadingPosition.epub(cfi: 'epubcfi(p2)', href: _ch2),
          ),
        };
    for (final MapEntry<String, Future<void> Function(EpubReaderAdapter)> act
        in acts.entries) {
      testWidgets('the cap\'s fallback with nothing reported saves nothing '
          'until the reader acts: ${act.key}', (WidgetTester tester) async {
        final _Reader reader = _open(
          const ReadingPosition.epub(
            cfi: _savedCfi,
            href: _ch2,
            progression: 0.5,
          ),
        );
        await tester.pump(const Duration(seconds: 10));

        expect(reader.ready, isTrue);
        expect(reader.calls, <String>['display $_ch2']);
        expect(reader.emitted, isEmpty);

        reader.adapter.handleRelocated(_loc(page: 1));
        await tester.pump();
        expect(reader.emitted, isEmpty);

        await act.value(reader.adapter);
        reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(p2)', page: 2));
        await tester.pump();

        expect(reader.emitted.single.position.cfi, 'epubcfi(p2)');
        expect(reader.errors, isEmpty);

        await _close(tester, reader);
      });
    }

    testWidgets('leaving while the open is still loading saves nothing, even '
        'after the clock and a late page', (WidgetTester tester) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async => saved.add(p),
      );
      final _Reader reader = _open(
        const ReadingPosition.epub(
          cfi: _savedCfi,
          href: _ch2,
          progression: 0.5,
          totalProgression: 0.4,
        ),
      );
      reader.adapter.progress.listen((ReaderProgress p) {
        saver.report(p.position);
      });
      // A stale first page: the href is shown, and the spinner is still up.
      reader.adapter.handleRelocated(_loc(href: _ch3, page: 1));
      await tester.pump(const Duration(seconds: 5));
      expect(reader.ready, isFalse);

      // Back: the shell saves what is pending, and the reader goes.
      await saver.flush();
      reader.adapter.dispose();
      await tester.pump(const Duration(seconds: 6));
      reader.adapter.handleRelocated(_loc(page: 5));
      await tester.pump(const Duration(seconds: 2));

      expect(reader.emitted, isEmpty);
      expect(saved, isEmpty);
      expect(reader.calls, <String>['display $_ch2']);

      saver.dispose();
    });

    testWidgets('a goTo whose href never shows still settles on the page that '
        'was there', (WidgetTester tester) async {
      final _Reader reader = await _settledReader(tester);

      await reader.adapter.goTo(
        const ReadingPosition.epub(href: _ch3, progression: 0.5),
      );
      await tester.pump(const Duration(seconds: 11));

      expect(reader.calls, <String>['display $_ch3'], reason: 'no display 0');
      expect(reader.emitted.single.position.href, _ch2);
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('with no href the timeout settles and shows the start, which '
        'is never saved as the place', (WidgetTester tester) async {
      final _Reader reader = _open(const ReadingPosition.epub(cfi: _savedCfi));
      await tester.pump(const Duration(seconds: 11));

      expect(reader.calls, <String>['display 0']);
      expect(reader.ready, isTrue);

      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      await tester.pump();

      expect(reader.emitted, isEmpty, reason: 'no 0% over the saved place');
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('when the start never shows either, it settles with nothing '
        'at 10 s, shows the start once more, and no load error', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(const ReadingPosition.epub(cfi: _savedCfi));
      // With no href, a display error takes the start.
      reader.adapter.handleDisplayError();
      expect(reader.calls, <String>['display 0']);
      await tester.pump(const Duration(milliseconds: 9900));
      expect(reader.ready, isFalse);

      await tester.pump(const Duration(milliseconds: 200));

      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);
      expect(reader.calls, <String>['display 0', 'display 0']);

      await _close(tester, reader);
    });

    testWidgets('one clock: the href shown on a display error at 9 s doesn\'t '
        'extend the open, which settles with nothing at 10 s', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2),
      );
      await tester.pump(const Duration(seconds: 9));
      reader.adapter.handleDisplayError();
      expect(reader.calls, <String>['display $_ch2']);
      expect(reader.ready, isFalse);

      await tester.pump(const Duration(milliseconds: 1100));

      expect(reader.ready, isTrue);
      // Nothing was reported, so the href is shown again after the spinner.
      expect(reader.calls, <String>['display $_ch2', 'display $_ch2']);
      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('one clock: the start shown on a display error at 9 s doesn\'t '
        'extend the open, which settles on the last page at 10 s', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2),
      );
      // Stale: the href is shown.
      reader.adapter.handleRelocated(_loc(href: _ch3, page: 1));
      expect(reader.calls, <String>['display $_ch2']);
      await tester.pump(const Duration(seconds: 9));
      // The href can't be shown: the start is.
      reader.adapter.handleDisplayError();
      expect(reader.calls, <String>['display $_ch2', 'display 0']);
      expect(reader.ready, isFalse);

      await tester.pump(const Duration(milliseconds: 1100));

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['display $_ch2', 'display 0']);
      expect(reader.emitted, isEmpty);

      // The start's page, late: never saved as the place.
      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      await tester.pump();

      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('a bad path in the right spine item lands on that chapter', (
      WidgetTester tester,
    ) async {
      // epub.js shows the chapter's first page instead of the bad path.
      const String bad = 'epubcfi(/6/16!/4/2/999:0)';
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: bad, href: _ch3, progression: 0.5),
      );
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(/6/16!/4/2/1:0)', href: _ch3, page: 1, pages: 5),
      );
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(/6/16!/4/2/9:0)', href: _ch3, page: 2, pages: 5),
      );
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(/6/16!/4/2/1:0)', href: _ch3, page: 1, pages: 5),
      );
      await tester.pump();

      expect(reader.calls, <String>['next', 'previous']);
      expect(reader.ready, isTrue);
      expect(reader.emitted.single.position.href, _ch3);

      await _close(tester, reader);
    });

    testWidgets('with a page on screen after 10 s it settles there, and saves '
        'nothing until the reader acts', (WidgetTester tester) async {
      final _Reader reader = _open(
        const ReadingPosition.epub(href: _ch2, progression: 0.5),
      );
      reader.adapter.handleRelocated(_loc(page: 1));
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(p2)', page: 2));
      await tester.pump(const Duration(seconds: 5));
      expect(reader.ready, isFalse);
      expect(reader.emitted, isEmpty);

      await tester.pump(const Duration(seconds: 6));

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['next', 'next']);
      expect(reader.emitted, isEmpty, reason: 'page 2 isn\'t the saved page 5');

      // A touch, then the viewer reports the page again.
      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(p2)', page: 2));
      await tester.pump();

      expect(reader.emitted.single.position.cfi, 'epubcfi(p2)');

      await _close(tester, reader);
    });

    testWidgets('the clock starts when the renderer is mounted', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _Reader(null);
      await tester.pump(const Duration(seconds: 11));
      expect(reader.ready, isFalse);
      expect(reader.calls, isEmpty);

      reader.adapter.handleRendererMounted();
      await tester.pump(const Duration(milliseconds: 9900));
      expect(reader.ready, isFalse);
      expect(reader.calls, isEmpty);

      await tester.pump(const Duration(milliseconds: 200));
      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['display 0']);

      await _close(tester, reader);
    });
  });

  group('no false 0% (DECISION-18)', () {
    testWidgets('a 40% position is saved, then a report without locations '
        'at 0% leaves 40%', (WidgetTester tester) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async => saved.add(p),
      );
      final _Reader reader = _open(
        const ReadingPosition.epub(cfi: _savedCfi, href: _ch2),
      );
      reader.adapter.progress.listen((ReaderProgress p) {
        saver.report(p.position);
      });

      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, progress: 0.4));
      await tester.pump(const Duration(seconds: 2));
      expect(saved.single.totalProgression, 0.4);

      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(next)', progress: 0, ready: false),
      );
      await tester.pump(const Duration(seconds: 2));

      expect(saved, hasLength(1));
      expect(saved.single.totalProgression, 0.4);
      expect(reader.emitted, hasLength(1));

      saver.dispose();
      await _close(tester, reader);
    });

    testWidgets('a report marked with locations is not emitted until the '
        'locations have loaded', (WidgetTester tester) async {
      final _Reader reader = _open(null, locations: false);
      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      await tester.pump();
      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty);

      reader.adapter.handleLocationLoaded();
      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0.01));
      await tester.pump();
      expect(reader.emitted.single.position.totalProgression, 0.01);

      await _close(tester, reader);
    });
  });

  group('taps', () {
    testWidgets('a short touch that barely moves is a tap at the up point', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 5, 9);
      final _Reader reader = _open(null, now: () => time);

      reader.adapter.handleTouchDown(0.5, 0.5);
      time = time.add(const Duration(milliseconds: 120));
      reader.adapter.handleTouchUp(0.52, 0.49);
      await tester.pump();

      expect(reader.taps, hasLength(1));
      expect(reader.taps.single.x, 0.52);
      expect(reader.taps.single.y, 0.49);

      await _close(tester, reader);
    });

    testWidgets('a touch that moves more than 0.03 is not a tap', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 5, 9);
      final _Reader reader = _open(null, now: () => time);

      reader.adapter.handleTouchDown(0.5, 0.5);
      time = time.add(const Duration(milliseconds: 100));
      reader.adapter.handleTouchUp(0.56, 0.5);
      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleTouchUp(0.5, 0.45);
      await tester.pump();

      expect(reader.taps, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('a touch of 300 ms or more is not a tap', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 5, 9);
      final _Reader reader = _open(null, now: () => time);

      reader.adapter.handleTouchDown(0.9, 0.5);
      time = time.add(const Duration(milliseconds: 400));
      reader.adapter.handleTouchUp(0.9, 0.5);
      reader.adapter.handleTouchDown(0.9, 0.5);
      time = time.add(const Duration(milliseconds: 300));
      reader.adapter.handleTouchUp(0.9, 0.5);
      await tester.pump();

      expect(reader.taps, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('no taps while text is selected, nor the touch that clears '
        'it; taps return after', (WidgetTester tester) async {
      final _Reader reader = _open(null);

      reader.adapter.handleSelection();
      reader.adapter.handleTouchDown(0.9, 0.5);
      reader.adapter.handleTouchUp(0.9, 0.5);

      // The tap above cleared the selection; select again.
      reader.adapter.handleSelection();
      reader.adapter.handleTouchDown(0.9, 0.5);
      reader.adapter.handleDeselection();
      reader.adapter.handleTouchUp(0.9, 0.5);
      await tester.pump();
      expect(reader.taps, isEmpty);

      reader.adapter.handleTouchDown(0.9, 0.5);
      reader.adapter.handleTouchUp(0.9, 0.5);
      await tester.pump();
      expect(reader.taps, hasLength(1));

      await _close(tester, reader);
    });

    testWidgets('dragging the selection handles counts as a selection', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(null);

      reader.adapter.handleSelection();
      reader.adapter.handleDeselection();
      reader.adapter.handleSelection();
      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleTouchUp(0.5, 0.5);
      await tester.pump();

      expect(reader.taps, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('a short still touch while text is selected clears the '
        'selection and is not a tap; the next touch is', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 5, 9);
      final _Reader reader = _open(null, now: () => time);
      reader.adapter.handleSelection();
      expect(reader.adapter.selecting.value, isTrue);

      reader.adapter.handleTouchDown(0.5, 0.5);
      time = time.add(const Duration(milliseconds: 100));
      reader.adapter.handleTouchUp(0.5, 0.5);
      await tester.pump();

      expect(reader.taps, isEmpty);
      expect(
        reader.calls.where((String c) => c == 'clearSelection'),
        hasLength(1),
      );
      expect(
        reader.adapter.selecting.value,
        isFalse,
        reason: 'before selectionCleared arrives',
      );

      reader.adapter.handleTouchDown(0.2, 0.5);
      time = time.add(const Duration(milliseconds: 100));
      reader.adapter.handleTouchUp(0.2, 0.5);
      await tester.pump();

      expect(reader.taps, hasLength(1));
      expect(reader.taps.single.x, 0.2);
      expect(
        reader.calls.where((String c) => c == 'clearSelection'),
        hasLength(1),
      );

      await _close(tester, reader);
    });

    testWidgets('a long press that makes the selection clears nothing', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 5, 9);
      final _Reader reader = _open(null, now: () => time);

      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleSelection();
      time = time.add(const Duration(milliseconds: 500));
      reader.adapter.handleTouchUp(0.5, 0.5);
      await tester.pump();

      expect(reader.taps, isEmpty);
      expect(reader.calls, isNot(contains('clearSelection')));
      expect(reader.adapter.selecting.value, isTrue);

      await _close(tester, reader);
    });

    testWidgets('a drag while text is selected clears nothing', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 5, 9);
      final _Reader reader = _open(null, now: () => time);
      reader.adapter.handleSelection();

      reader.adapter.handleTouchDown(0.5, 0.5);
      time = time.add(const Duration(milliseconds: 100));
      reader.adapter.handleTouchUp(0.6, 0.5);
      await tester.pump();

      expect(reader.taps, isEmpty);
      expect(reader.calls, isNot(contains('clearSelection')));
      expect(reader.adapter.selecting.value, isTrue);

      await _close(tester, reader);
    });

    testWidgets('a down with no up emits nothing, and the next full touch '
        'taps at its own point', (WidgetTester tester) async {
      DateTime time = DateTime(2026, 12, 5, 9);
      final _Reader reader = _open(null, now: () => time);

      // A touch on a link: the viewer sends the down and skips the up.
      reader.adapter.handleTouchDown(0.1, 0.1);
      await tester.pump();
      expect(reader.taps, isEmpty);

      reader.adapter.handleTouchDown(0.8, 0.5);
      time = time.add(const Duration(milliseconds: 100));
      reader.adapter.handleTouchUp(0.8, 0.5);
      await tester.pump();

      expect(reader.taps, hasLength(1));
      expect(reader.taps.single.x, 0.8);
      expect(reader.taps.single.y, 0.5);

      await _close(tester, reader);
    });

    testWidgets('the selection state follows the viewer, and a clear that '
        'fails is reported', (WidgetTester tester) async {
      final _Reader reader = _open(null);
      final List<bool> seen = <bool>[];
      reader.adapter.selecting.addListener(
        () => seen.add(reader.adapter.selecting.value),
      );

      reader.adapter.handleSelection();
      reader.adapter.handleDeselection();
      expect(seen, <bool>[true, false]);

      reader.navigator.clearThrows = true;
      reader.adapter.handleSelection();
      reader.adapter.clearSelection();

      expect(reader.adapter.selecting.value, isFalse);
      expect(tester.takeException(), isA<StateError>());

      await _close(tester, reader);
      reader.adapter.handleSelection();
      reader.adapter.clearSelection();
    });

    testWidgets('an up with no down is not a tap', (WidgetTester tester) async {
      final _Reader reader = _open(null);
      reader.adapter.handleTouchUp(0.5, 0.5);
      await tester.pump();

      expect(reader.taps, isEmpty);

      await _close(tester, reader);
    });
  });

  group('chapter title', () {
    final List<EpubChapter> toc = <EpubChapter>[
      _chapter('One', _ch1),
      _chapter(' Two\n', _ch2, <EpubChapter>[
        _chapter('Two, part B', '$_ch3#b'),
      ]),
    ];

    testWidgets('is the contents entry for the page\'s file, depth first', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(null);
      reader.adapter.handleChaptersLoaded(toc);
      reader.adapter.handleRelocated(_loc(href: _ch2));
      reader.adapter.handleRelocated(_loc(href: _ch3, cfi: 'epubcfi(c3)'));
      await tester.pump();

      expect(reader.emitted.map((ReaderProgress p) => p.chapterTitle), <String>[
        'Two',
        'Two, part B',
      ]);

      await _close(tester, reader);
    });

    testWidgets('with no match it keeps the last title, null at first', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(null);
      reader.adapter.handleChaptersLoaded(toc);
      reader.adapter.handleRelocated(_loc(href: 'Text/cover.xhtml'));
      reader.adapter.handleRelocated(_loc(href: _ch1, cfi: 'epubcfi(c1)'));
      reader.adapter.handleRelocated(
        _loc(href: 'Text/ch1_split.xhtml', cfi: 'epubcfi(c1s)'),
      );
      await tester.pump();

      expect(
        reader.emitted.map((ReaderProgress p) => p.chapterTitle),
        <String?>[null, 'One', 'One'],
      );

      await _close(tester, reader);
    });

    testWidgets('chapters that load late re-emit the settled position with '
        'its title', (WidgetTester tester) async {
      final _Reader reader = _open(null);
      reader.adapter.handleRelocated(_loc(href: _ch2));
      await tester.pump();
      expect(reader.emitted.single.chapterTitle, isNull);

      reader.adapter.handleChaptersLoaded(toc);
      await tester.pump();

      expect(reader.emitted, hasLength(2));
      expect(reader.emitted.last.chapterTitle, 'Two');
      expect(reader.emitted.last.position, reader.emitted.first.position);

      await _close(tester, reader);
    });

    testWidgets('chapters that load before the restore settles emit nothing', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(null);
      reader.adapter.handleChaptersLoaded(toc);
      await tester.pump();

      expect(reader.emitted, isEmpty);

      await _close(tester, reader);
    });
  });

  group('goTo', () {
    testWidgets('a cfi is displayed, and its page emitted', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledReader(tester);

      await reader.adapter.goTo(
        const ReadingPosition.epub(cfi: 'epubcfi(mark)', href: _ch3),
      );
      expect(reader.calls, <String>['display epubcfi(mark)']);

      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(mark)', href: _ch3));
      await tester.pump();
      expect(reader.emitted.single.position.cfi, 'epubcfi(mark)');

      await _close(tester, reader);
    });

    testWidgets('an href with a progression steps to its page and emits only '
        'that page', (WidgetTester tester) async {
      final _Reader reader = await _settledReader(tester);

      await reader.adapter.goTo(
        const ReadingPosition.epub(href: _ch3, progression: 0.5),
      );
      expect(reader.calls, <String>['display $_ch3']);

      reader.adapter.handleRelocated(_loc(href: _ch3, page: 1, pages: 3));
      reader.adapter.handleRelocated(_loc(href: _ch3, page: 2, pages: 3));
      await tester.pump();

      expect(reader.calls, <String>['display $_ch3', 'next']);
      expect(reader.emitted, hasLength(1));
      expect(reader.emitted.single.position.progression, 0.5);

      await _close(tester, reader);
    });

    testWidgets('a contents href with no progression settles at the chapter '
        'start', (WidgetTester tester) async {
      final _Reader reader = await _settledReader(tester);

      await reader.adapter.goTo(const ReadingPosition.epub(href: '$_ch3#b'));
      reader.adapter.handleRelocated(_loc(href: _ch3, page: 2));
      await tester.pump();

      expect(reader.calls, <String>['display $_ch3#b']);
      expect(reader.emitted.single.position.href, _ch3);

      await _close(tester, reader);
    });

    testWidgets('a fraction of the book jumps there', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledReader(tester);

      await reader.adapter.goTo(
        const ReadingPosition.epub(totalProgression: 0.75),
      );
      expect(reader.calls, <String>['progress 0.75']);

      reader.adapter.handleRelocated(_loc(href: _ch3, progress: 0.75));
      await tester.pump();
      expect(reader.emitted.single.position.totalProgression, 0.75);

      await _close(tester, reader);
    });

    testWidgets('a target that can\'t be shown leaves the reader where it '
        'is', (WidgetTester tester) async {
      final _Reader reader = await _settledReader(tester);

      await reader.adapter.goTo(const ReadingPosition.epub(href: 'gone.xhtml'));
      reader.adapter.handleDisplayError();
      await tester.pump();

      expect(reader.calls, <String>['display gone.xhtml']);

      reader.adapter.handleRelocated(_loc(page: 2));
      await tester.pump();
      expect(reader.emitted.last.position.href, _ch2);

      await _close(tester, reader);
    });
  });

  group('navigation', () {
    testWidgets('next and previous go through the navigator', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledReader(tester);

      await reader.adapter.next();
      await reader.adapter.previous();

      expect(reader.calls, <String>['next', 'previous']);

      await _close(tester, reader);
    });
  });

  group('contents', () {
    testWidgets('maps the chapter tree to href targets', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(null);
      List<ContentsEntry>? entries;
      reader.adapter.contents().then((List<ContentsEntry> e) => entries = e);
      await tester.pump();
      expect(entries, isNull, reason: 'it waits for the chapters');

      reader.adapter.handleChaptersLoaded(<EpubChapter>[
        _chapter('One', _ch1),
        _chapter('Two', _ch2, <EpubChapter>[_chapter('Two B', '$_ch2#b')]),
      ]);
      await tester.pump();

      expect(entries!.map((ContentsEntry e) => e.title), <String>[
        'One',
        'Two',
      ]);
      expect(entries![0].target, const ReadingPosition.epub(href: _ch1));
      expect(entries![0].children, isEmpty);
      expect(entries![1].children.single.title, 'Two B');
      expect(
        entries![1].children.single.target,
        const ReadingPosition.epub(href: '$_ch2#b'),
      );

      await _close(tester, reader);
    });

    testWidgets('a load error gives an empty list and a load error', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(null);
      List<ContentsEntry>? entries;
      reader.adapter.contents().then((List<ContentsEntry> e) => entries = e);

      const EpubLoadException failure = EpubLoadException('not an EPUB');
      reader.adapter.handleLoadError(failure);
      await tester.pump();

      expect(entries, isEmpty);
      expect(reader.errors.single.message, 'not an EPUB');
      expect(reader.errors.single.cause, failure);
      expect(reader.ready, isFalse);

      await _close(tester, reader);
    });
  });

  group('settings', () {
    const ReaderPalettes palettes = ReaderPalettes();

    testWidgets('before the book loads, the settings go to the renderer, '
        'not the viewer, with the CSS for its width', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _Reader(null);
      const ReadingSettings sepia = ReadingSettings(
        theme: ReaderThemeKind.sepia,
      );
      await reader.adapter.applySettings(sepia);

      late BuildContext context;
      Widget? renderer;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(
            builder: (BuildContext built) {
              context = built;
              renderer = reader.adapter.buildRenderer(built);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      final Widget screen = (renderer! as LayoutBuilder).builder(
        context,
        BoxConstraints.tight(const Size(412, 860)),
      );
      await tester.pump();

      expect(reader.calls, isEmpty);
      final EpubTheme theme = (screen as EpubReaderScreen).theme;
      expect(
        (theme.backgroundDecoration! as BoxDecoration).color,
        palettes.sepia.page,
      );
      expect(theme.foregroundColor, palettes.sepia.text);
      expect(theme.customCss, readerCss(sepia, palettes.sepia, 412));

      await _close(tester, reader);
    });

    testWidgets('with no settings applied, the open sends the ones the '
        'renderer was built with', (WidgetTester tester) async {
      final _Reader reader = _Reader(null);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(
            builder: (BuildContext context) {
              reader.adapter.buildRenderer(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      reader.adapter.handleEpubLoaded();
      await tester.pump();

      expect(reader.calls, <String>['theme', 'relayout']);
      expect(
        reader.navigator.themes.single.customCss,
        readerCss(
          ReadingSettings.forBrightness(Brightness.light),
          palettes.light,
          0,
        ),
      );

      await _close(tester, reader);
    });

    testWidgets('settings applied before the load send nothing; at the load '
        'only the latest go out, once', (WidgetTester tester) async {
      final _Reader reader = _Reader(null);
      const ReadingSettings latest = ReadingSettings(
        theme: ReaderThemeKind.dark,
        fontSize: 25,
      );
      await reader.adapter.applySettings(
        const ReadingSettings(theme: ReaderThemeKind.sepia),
      );
      await reader.adapter.applySettings(latest);
      await tester.pump();
      expect(reader.calls, isEmpty);

      reader.adapter.handleRendererMounted();
      reader.adapter.handleEpubLoaded();
      reader.adapter.handleEpubLoaded();
      await tester.pump();

      expect(reader.calls, <String>['theme', 'relayout']);
      final EpubTheme theme = reader.navigator.themes.single;
      expect(theme.foregroundColor, palettes.dark.text);
      expect(theme.customCss, readerCss(latest, palettes.dark, 0));

      await _close(tester, reader);
    });

    test('every control, a theme that covers the page, no extra actions', () {
      final EpubReaderAdapter adapter = EpubReaderAdapter(
        file: File('book.epub'),
        navigator: _FakeNavigator(),
      );
      expect(adapter.capabilities.controls, ReaderControl.values.toSet());
      expect(adapter.capabilities.themeCoversPage, isTrue);
      expect(adapter.extraActions, isEmpty);
      adapter.dispose();
    });
  });

  group('readerCss', () {
    const ReaderPalettes palettes = ReaderPalettes();
    const ReadingSettings base = ReadingSettings(theme: ReaderThemeKind.light);
    const String text = 'body, p, li, div, dt, dd, blockquote';

    test('html and body carry the page and text colours as lower-case '
        '#rrggbb, and the font size', () {
      const Map<ReaderThemeKind, (String, String)> colours =
          <ReaderThemeKind, (String, String)>{
            ReaderThemeKind.light: ('#ffffff', '#1b1b1f'),
            ReaderThemeKind.sepia: ('#f4e9dc', '#3d2e1e'),
            ReaderThemeKind.dark: ('#121212', '#e3e3e3'),
          };
      for (final ReaderThemeKind kind in ReaderThemeKind.values) {
        final Map<String, dynamic> css = readerCss(
          ReadingSettings(theme: kind, fontSize: 22),
          palettes.paletteFor(kind),
          412,
        );
        final (String page, String ink) = colours[kind]!;
        for (final String selector in <String>['html', 'body']) {
          expect(css[selector], <String, String>{
            'background-color': '$page !important',
            'color': '$ink !important',
            'font-size': '22px !important',
          }, reason: '$kind $selector');
        }
      }
    });

    test('the line height is written as given, with no trailing zeros', () {
      final Map<double, String> written = <double, String>{
        1.4: '1.4 !important',
        1.6: '1.6 !important',
        1.8: '1.8 !important',
        2: '2 !important',
      };
      for (final MapEntry<double, String> entry in written.entries) {
        final Map<String, dynamic> css = readerCss(
          base.copyWith(lineHeight: entry.key),
          palettes.light,
          412,
        );
        expect((css[text] as Map<String, dynamic>)['line-height'], entry.value);
      }
    });

    test('the book\'s typeface sets no family; serif and sans set theirs', () {
      Map<String, dynamic> textRule(ReaderTypeface typeface) =>
          readerCss(
                base.copyWith(typeface: typeface),
                palettes.light,
                412,
              )[text]
              as Map<String, dynamic>;

      expect(textRule(ReaderTypeface.book).containsKey('font-family'), isFalse);
      expect(textRule(ReaderTypeface.serif)['font-family'], 'serif !important');
      expect(
        textRule(ReaderTypeface.sans)['font-family'],
        'sans-serif !important',
      );
    });

    test('every value is !important', () {
      for (final ReaderTypeface typeface in ReaderTypeface.values) {
        final Map<String, dynamic> css = readerCss(
          base.copyWith(typeface: typeface),
          palettes.sepia,
          360,
        );
        expect(css.keys, <String>['html', 'body', text, 'body > *']);
        for (final Object? rule in css.values) {
          for (final Object? value in (rule as Map<String, dynamic>).values) {
            expect(value, endsWith(' !important'));
          }
        }
      }
    });

    test('the margin inset is the margin less half the column gap, never '
        'below 0, and always sent', () {
      String inset(int margin, double width) {
        final Map<String, dynamic> rule =
            readerCss(
                  base.copyWith(margin: margin),
                  palettes.light,
                  width,
                )['body > *']
                as Map<String, dynamic>;
        expect(rule['padding-right'], rule['padding-left']);
        return rule['padding-left'] as String;
      }

      // 412 px: a gap of 34, so 17 px of it on each side already.
      expect(inset(16, 412), '0px !important');
      expect(inset(24, 412), '7px !important');
      expect(inset(32, 412), '15px !important');
      // 360 px: a gap of 30.
      expect(inset(16, 360), '1px !important');
      expect(inset(24, 360), '9px !important');
      expect(inset(32, 360), '17px !important');
      // An unknown width has no gap.
      expect(inset(16, 0), '16px !important');
      expect(inset(24, 0), '24px !important');
      expect(inset(32, 0), '32px !important');
    });
  });

  group('the open', () {
    const ReaderPalettes palettes = ReaderPalettes();
    const ReadingSettings settings = ReadingSettings(
      theme: ReaderThemeKind.dark,
      fontSize: 25,
    );
    const ReadingPosition saved = ReadingPosition.epub(
      cfi: _savedCfi,
      href: _ch2,
      progression: 0.5,
      totalProgression: 0.4,
    );

    testWidgets('the full settings and a relayout go out at the first '
        'section; once the restore settles the open position is shown '
        'again, and ready waits for it', (WidgetTester tester) async {
      final _Reader reader = await _openWith(
        tester,
        settings,
        initial: saved,
        width: 412,
      );
      expect(reader.calls, <String>['theme', 'relayout']);
      expect(
        reader.navigator.themes.single.customCss,
        readerCss(settings, palettes.dark, 412),
      );

      // The restore settles.
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      expect(reader.calls, <String>['theme', 'relayout', 'display $_savedCfi']);
      expect(reader.ready, isFalse);

      // The open position's relocation settles.
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      expect(reader.ready, isTrue);
      expect(reader.calls, hasLength(3));
      expect(reader.emitted.last.position.cfi, _savedCfi);

      await _close(tester, reader);
    });

    testWidgets('the first change after the open keeps the open position', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _openWith(tester, settings, initial: saved);
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      expect(reader.ready, isTrue);
      // The viewer reports another page by itself.
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(drift)', page: 4));
      await tester.pump();
      reader.navigator.calls.clear();

      await reader.adapter.applySettings(settings.copyWith(fontSize: 28));
      await tester.pump();

      expect(reader.calls, <String>['theme', 'relayout', 'display $_savedCfi']);

      await _close(tester, reader);
    });

    testWidgets('with no saved position, ready completes when the restore '
        'settles and no display goes out', (WidgetTester tester) async {
      final _Reader reader = await _openWith(tester, settings);
      expect(reader.calls, <String>['theme', 'relayout']);
      expect(reader.ready, isFalse);

      reader.adapter.handleRelocated(_loc(href: _ch1, progress: 0));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['theme', 'relayout']);

      await _close(tester, reader);
    });

    testWidgets('with no settings and no renderer, nothing goes out and the '
        'restore alone completes ready', (WidgetTester tester) async {
      final _Reader reader = _open(saved);
      await tester.pump();
      expect(reader.calls, isEmpty);

      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('a change made during the open goes out after it', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _openWith(tester, settings, initial: saved);
      await reader.adapter.applySettings(
        settings.copyWith(theme: ReaderThemeKind.sepia),
      );
      await tester.pump();
      expect(reader.calls, <String>['theme', 'relayout']);

      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_savedCfi',
        'theme',
      ]);
      expect(reader.navigator.themes.last.foregroundColor, palettes.sepia.text);

      await _close(tester, reader);
    });

    testWidgets('an open that settles off its target at the timeout doesn\'t '
        'show the open position again, and ready completes', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _openWith(tester, settings, initial: saved);
      expect(reader.calls, <String>['theme', 'relayout']);

      await tester.pump(const Duration(seconds: 11));

      expect(reader.ready, isTrue);
      // The timeout's href, and no second display of the saved CFI.
      expect(reader.calls, <String>['theme', 'relayout', 'display $_ch2']);
      expect(reader.calls, isNot(contains('display $_savedCfi')));
      expect(reader.emitted, isEmpty);
      expect(reader.errors, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('when the open position shown again never reports, ready '
        'completes at the timeout, and nothing more is saved until the reader '
        'acts', (WidgetTester tester) async {
      final _Reader reader = await _openWith(tester, settings, initial: saved);
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      expect(reader.calls, <String>['theme', 'relayout', 'display $_savedCfi']);
      expect(reader.emitted.single.position.cfi, _savedCfi);
      expect(reader.ready, isFalse);

      await tester.pump(const Duration(seconds: 11));

      expect(reader.ready, isTrue);
      expect(reader.calls, hasLength(3));

      // A late page from the re-display, which may not be the saved one.
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(drift)', page: 4));
      await tester.pump();
      expect(reader.emitted, hasLength(1));

      await reader.adapter.next();
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(p6)', page: 6));
      await tester.pump();
      expect(reader.emitted.last.position.cfi, 'epubcfi(p6)');
      expect(reader.emitted, hasLength(2));

      await _close(tester, reader);
    });

    for (final String step in <String>['updateTheme', 'relayout']) {
      testWidgets('a viewer that throws in $step during the open is '
          'reported, and ready still completes', (WidgetTester tester) async {
        final FlutterExceptionHandler? previous = FlutterError.onError;
        final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
        FlutterError.onError = reported.add;
        try {
          final _Reader reader = _Reader(saved);
          if (step == 'updateTheme') {
            reader.navigator.themeError = StateError('no web view');
          } else {
            reader.navigator.relayoutError = StateError('no web view');
          }
          await reader.adapter.applySettings(settings);
          reader.adapter.handleRendererMounted();
          reader.adapter.handleEpubLoaded();
          reader.adapter.handleLocationLoaded();
          await tester.pump();
          reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
          await tester.pump();
          reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
          await tester.pump();

          expect(reader.ready, isTrue);
          expect(reader.calls, <String>[
            'theme',
            'relayout',
            'display $_savedCfi',
          ]);
          await _close(tester, reader);
        } finally {
          FlutterError.onError = previous;
        }
        expect(reported, hasLength(1));
        expect(reported.single.exception, isA<StateError>());
      });
    }
  });

  group('settings changes', () {
    const ReaderPalettes palettes = ReaderPalettes();
    const ReadingSettings light = ReadingSettings(theme: ReaderThemeKind.light);

    testWidgets('a colour-only change sends the theme and re-displays '
        'nothing; the same settings again send nothing', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledWith(tester, light);

      await reader.adapter.applySettings(
        light.copyWith(theme: ReaderThemeKind.dark, themeFollowsApp: false),
      );
      await tester.pump();

      expect(reader.calls, <String>['theme']);
      expect(
        reader.navigator.themes.single.foregroundColor,
        palettes.dark.text,
      );

      await reader.adapter.applySettings(
        light.copyWith(theme: ReaderThemeKind.dark, themeFollowsApp: false),
      );
      await tester.pump();
      expect(reader.calls, <String>['theme']);

      await _close(tester, reader);
    });

    testWidgets('a font size change relayouts and shows the last emitted '
        'position again', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();

      expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);
      expect(
        _rule(reader.navigator.themes.single, 'html')['font-size'],
        '22px !important',
      );

      await _close(tester, reader);
    });

    testWidgets('consecutive changes keep the first anchor; a touch or a '
        'page turn moves it to the newest position', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledWith(tester, light);

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      // The re-display settles a page off.
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(B)', page: 2));
      await tester.pump();
      expect(reader.emitted.last.position.cfi, 'epubcfi(B)');
      reader.navigator.calls.clear();

      await reader.adapter.applySettings(light.copyWith(fontSize: 28));
      await tester.pump();
      expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(B)', page: 2));
      await tester.pump();

      // A touch on the page, then a swipe to C.
      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleTouchUp(0.2, 0.5);
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(C)', page: 3));
      await tester.pump();
      reader.navigator.calls.clear();

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      expect(reader.calls, <String>['theme', 'relayout', 'display epubcfi(C)']);
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(C)', page: 3));
      await tester.pump();

      // A page turn to D.
      await reader.adapter.next();
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(D)', page: 4));
      await tester.pump();
      reader.navigator.calls.clear();

      await reader.adapter.applySettings(light.copyWith(fontSize: 18));
      await tester.pump();
      expect(reader.calls, <String>['theme', 'relayout', 'display epubcfi(D)']);

      await _close(tester, reader);
    });

    testWidgets('a goTo from outside moves the anchor too', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledWith(tester, light);
      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: _cfiA));
      await tester.pump();

      await reader.adapter.goTo(
        const ReadingPosition.epub(cfi: 'epubcfi(mark)', href: _ch3),
      );
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(mark)', href: _ch3));
      await tester.pump();
      reader.navigator.calls.clear();

      await reader.adapter.applySettings(light.copyWith(fontSize: 25));
      await tester.pump();
      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display epubcfi(mark)',
      ]);

      await _close(tester, reader);
    });

    testWidgets('the typeface going back to the book\'s own re-renders; '
        'every other typeface change relayouts', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);

      await reader.adapter.applySettings(
        light.copyWith(typeface: ReaderTypeface.serif),
      );
      await tester.pump();
      // Each change waits for its re-anchor's page.
      reader.adapter.handleRelocated(_loc(cfi: _cfiA));
      await tester.pump();
      await reader.adapter.applySettings(
        light.copyWith(typeface: ReaderTypeface.sans),
      );
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: _cfiA));
      await tester.pump();
      await reader.adapter.applySettings(light);
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA $_cfiA-end',
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA $_cfiA-end',
        'theme',
        'rerender',
        'display $_cfiA',
      ]);
      const String text = 'body, p, li, div, dt, dd, blockquote';
      expect(
        reader.navigator.themes.map(
          (EpubTheme theme) => _rule(theme, text)['font-family'],
        ),
        <String?>['serif !important', 'sans-serif !important', null],
      );

      await _close(tester, reader);
    });

    testWidgets('a margin change relayouts, shows the anchor again and sends '
        'the new inset', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(
        tester,
        light.copyWith(margin: 16),
        width: 412,
      );

      await reader.adapter.applySettings(light.copyWith(margin: 32));
      await tester.pump();

      expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);
      expect(
        _rule(reader.navigator.themes.single, 'body > *')['padding-left'],
        '15px !important',
      );

      await _close(tester, reader);
    });

    testWidgets('changes made while one is going out wait for it, collapse '
        'to the newest, and go out in order', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      final Completer<void> gate = Completer<void>();
      reader.navigator.relayoutGate = gate;

      unawaited(reader.adapter.applySettings(light.copyWith(fontSize: 20)));
      unawaited(reader.adapter.applySettings(light.copyWith(fontSize: 22)));
      unawaited(reader.adapter.applySettings(light.copyWith(fontSize: 25)));
      await tester.pump();
      expect(reader.calls, <String>['theme', 'relayout']);

      reader.navigator.relayoutGate = null;
      gate.complete();
      await tester.pump();
      // The newest waits for the first one's page too.
      expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);

      reader.adapter.handleRelocated(_loc(cfi: _cfiA));
      await tester.pump();

      // With the newest waiting, the first doesn't check where it landed.
      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'theme',
        'relayout',
        'display $_cfiA',
      ]);
      expect(
        reader.navigator.themes.map(
          (EpubTheme theme) => _rule(theme, 'html')['font-size'],
        ),
        <String>['20px !important', '25px !important'],
      );

      await _close(tester, reader);
    });

    testWidgets('a new width after the load re-sends the settings as a '
        'layout change; the same width again sends nothing', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledWith(tester, light, width: 412);

      reader.adapter.handlePageWidth(360);
      expect(reader.calls, isEmpty, reason: 'it waits for a microtask');
      await tester.pump();

      expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);
      expect(
        _rule(reader.navigator.themes.single, 'body > *')['padding-left'],
        '9px !important',
      );

      reader.navigator.calls.clear();
      reader.adapter.handlePageWidth(360);
      await tester.pump();
      expect(reader.calls, isEmpty);

      await _close(tester, reader);
    });

    testWidgets('a relayout that throws is reported, and the anchor is still '
        'shown again', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.relayoutError = StateError('no web view');
      final FlutterExceptionHandler? previous = FlutterError.onError;
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      FlutterError.onError = reported.add;
      try {
        await reader.adapter.applySettings(light.copyWith(fontSize: 22));
        await tester.pump();
      } finally {
        FlutterError.onError = previous;
      }

      expect(reported, hasLength(1));
      expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);

      await _close(tester, reader);
    });
  });

  group('the landing check', () {
    const ReadingSettings light = ReadingSettings(theme: ReaderThemeKind.light);
    const ReadingSettings settings = ReadingSettings(
      theme: ReaderThemeKind.dark,
      fontSize: 25,
    );
    const ReadingPosition saved = ReadingPosition.epub(
      cfi: _savedCfi,
      href: _ch2,
      progression: 0.5,
      totalProgression: 0.4,
    );
    // The page before the anchor's, which the anchor's whitespace ends.
    const String before = 'epubcfi(before)';
    // The anchor's page, one on.
    const String after = 'epubcfi(after)';

    /// Nothing asked the viewer for text.
    void expectNoCheck(_Reader reader) =>
        expect(reader.calls, everyElement(isNot(startsWith('text '))));

    /// The CFIs of every position emitted.
    List<String?> emittedCfis(_Reader reader) => <String?>[
      for (final ReaderProgress progress in reader.emitted)
        progress.position.cfi,
    ];

    /// A reader settled at [_cfiA], after a font size change whose re-display
    /// landed on [before], where the check read a collapsed range and stepped
    /// on.
    Future<_Reader> steppedAfterChange(WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.between = '';
      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: before, page: 2));
      await tester.pump();
      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA $before-end',
        'next',
      ]);
      return reader;
    }

    testWidgets('the open re-anchors through the probe: a page-start CFI shown '
        'on the page before steps on once, ready waits for the saved page, '
        'and nothing is checked', (WidgetTester tester) async {
      final _Reader reader = await _openWith(tester, settings, initial: saved);
      reader.navigator.between = '';
      // The restore probes its way to the saved page.
      reader.adapter.handleRelocated(_loc(cfi: before, page: 4));
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'next',
        'display $_savedCfi',
      ]);

      // The re-display lands on the page before too.
      reader.adapter.handleRelocated(_loc(cfi: before, page: 4));
      await tester.pump();
      expect(reader.calls.sublist(4), <String>['next']);
      expect(reader.ready, isFalse);

      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls.sublist(4), <String>['next']);
      expectNoCheck(reader);
      expect(emittedCfis(reader), <String>[_savedCfi, _savedCfi]);

      await _close(tester, reader);
    });

    testWidgets('the open re-anchors a CFI saved before the href was kept the '
        'same way', (WidgetTester tester) async {
      final _Reader reader = await _openWith(
        tester,
        settings,
        initial: const ReadingPosition.epub(cfi: _savedCfi),
      );
      reader.navigator.between = '';
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      expect(reader.calls, <String>['theme', 'relayout', 'display $_savedCfi']);

      reader.adapter.handleRelocated(_loc(cfi: before, page: 4));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls.sublist(3), <String>['next']);
      expectNoCheck(reader);
      expect(reader.emitted.last.position.cfi, _savedCfi);

      await _close(tester, reader);
    });

    testWidgets('the open re-anchors a CFI that isn\'t a page start in this '
        'layout: the probe steps on and back, and settles on the page that '
        'holds it', (WidgetTester tester) async {
      // Saved under other settings: the CFI is inside the page that holds it.
      const String holds = 'epubcfi(/6/6!/4/2/24:0)';
      const String next = 'epubcfi(/6/6!/4/2/34:0)';
      final _Reader reader = await _openWith(tester, settings, initial: saved);
      reader.navigator.between = '';
      for (int run = 0; run < 2; run++) {
        reader.adapter.handleRelocated(_loc(cfi: holds, page: 5));
        reader.adapter.handleRelocated(_loc(cfi: next, page: 6));
        reader.adapter.handleRelocated(_loc(cfi: holds, page: 5));
        await tester.pump();
      }

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'next',
        'previous',
        'display $_savedCfi',
        'next',
        'previous',
      ]);
      expectNoCheck(reader);
      expect(emittedCfis(reader), <String>[holds, holds]);

      await _close(tester, reader);
    });

    testWidgets('the open re-anchors a CFI whose first page starts at it with '
        'no step and no check', (WidgetTester tester) async {
      final _Reader reader = await _openWith(tester, settings, initial: saved);
      reader.navigator.between = '';
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: _savedCfi, page: 5));
      await tester.pump();

      expect(reader.ready, isTrue);
      expect(reader.calls, <String>['theme', 'relayout', 'display $_savedCfi']);
      expect(emittedCfis(reader), <String>[_savedCfi, _savedCfi]);

      await _close(tester, reader);
    });

    testWidgets('after a layout change, an anchor on a page with only an image '
        'after it (whitespace text) stays put', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.between = '\n  ';

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(cover)', page: 1, pages: 2),
      );
      await tester.pump();
      // Nothing waits for a step: the next change goes out at once.
      await reader.adapter.applySettings(light.copyWith(fontSize: 25));
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA epubcfi(cover)-end',
        'theme',
        'relayout',
        'display $_cfiA',
      ]);
      expect(reader.emitted.last.position.cfi, 'epubcfi(cover)');

      await _close(tester, reader);
    });

    testWidgets('after a layout change, a page that starts at the anchor never '
        'steps, even when the text read is empty', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.between = '';

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: _cfiA, page: 2));
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA $_cfiA-end',
      ]);

      await _close(tester, reader);
    });

    testWidgets('after a layout change, blank text steps one page on, and the '
        'next change goes out only after that page', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await steppedAfterChange(tester);

      await reader.adapter.applySettings(light.copyWith(fontSize: 25));
      await tester.pump();
      expect(reader.calls, hasLength(5));

      reader.adapter.handleRelocated(_loc(cfi: after, page: 3));
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA $before-end',
        'next',
        'theme',
        'relayout',
        'display $_cfiA',
      ]);
      expect(reader.emitted.last.position.cfi, after);

      await _close(tester, reader);
    });

    testWidgets('the page the step lands on is saved (X13)', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await steppedAfterChange(tester);
      expect(reader.emitted.last.position.cfi, before);
      expect(reader.emitted.last.persist, isTrue);

      reader.adapter.handleRelocated(_loc(cfi: after, page: 3));
      await tester.pump();

      expect(reader.emitted.last.position.cfi, after);
      expect(reader.emitted.last.persist, isTrue);

      await _close(tester, reader);
    });

    testWidgets('the step doesn\'t move the anchor: the next change shows and '
        'checks the first CFI', (WidgetTester tester) async {
      final _Reader reader = await steppedAfterChange(tester);
      reader.adapter.handleRelocated(_loc(cfi: after, page: 3));
      await tester.pump();
      reader.navigator.calls.clear();
      reader.navigator.between = 'Alice was beginning';

      await reader.adapter.applySettings(light.copyWith(fontSize: 25));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(shown)', page: 2));
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA epubcfi(shown)-end',
      ]);

      await _close(tester, reader);
    });

    testWidgets('a repeat of the page the step left isn\'t the step\'s page', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await steppedAfterChange(tester);
      await reader.adapter.applySettings(light.copyWith(fontSize: 25));

      reader.adapter.handleRelocated(_loc(cfi: before, page: 2));
      await tester.pump();
      expect(reader.calls, hasLength(5));

      reader.adapter.handleRelocated(_loc(cfi: after, page: 3));
      await tester.pump();
      expect(reader.calls.sublist(5), <String>[
        'theme',
        'relayout',
        'display $_cfiA',
      ]);

      await _close(tester, reader);
    });

    final Map<String, EpubLocation> otherPages = <String, EpubLocation>{
      'the page shown is its chapter\'s last': _loc(
        cfi: before,
        page: 9,
        pages: 9,
      ),
      'the page shown has no page count': _loc(cfi: before, pages: null),
    };
    for (final MapEntry<String, EpubLocation> entry in otherPages.entries) {
      testWidgets('no check when ${entry.key}', (WidgetTester tester) async {
        final _Reader reader = await _settledWith(tester, light);
        reader.navigator.between = '';

        await reader.adapter.applySettings(light.copyWith(fontSize: 22));
        await tester.pump();
        reader.adapter.handleRelocated(entry.value);
        await tester.pump();

        expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);

        await _close(tester, reader);
      });
    }

    testWidgets('no check when the goTo fell back and settled in another '
        'chapter', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.between = '';

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      // A page in chapter 3: the CFI is stale, so the href is shown, and
      // when that can't be shown the reader stays on the chapter 3 page.
      reader.adapter.handleRelocated(_loc(cfi: before, href: _ch3, page: 2));
      reader.adapter.handleDisplayError();
      await tester.pump();

      expect(reader.emitted.last.position.href, _ch3);
      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'display $_ch2',
      ]);

      await _close(tester, reader);
    });

    testWidgets('no check when the anchor has no CFI', (
      WidgetTester tester,
    ) async {
      const ReadingPosition chapter = ReadingPosition.epub(
        href: _ch2,
        progression: 0.5,
      );
      final _Reader reader = await _openWith(
        tester,
        settings,
        initial: chapter,
      );
      reader.navigator.between = '';

      // The restore steps to page 5 of 9, and so does the open's re-display.
      for (int run = 0; run < 2; run++) {
        reader.adapter.handleRelocated(_loc(page: 1));
        await tester.pump();
        reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(page 5)', page: 5));
        await tester.pump();
      }
      expect(reader.ready, isTrue);
      reader.navigator.calls.clear();

      // The first change keeps the open position, which has no CFI.
      await reader.adapter.applySettings(settings.copyWith(fontSize: 28));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(page: 1));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(page 5)', page: 5));
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_ch2',
        'next',
      ]);

      await _close(tester, reader);
    });

    testWidgets('no check when the reader touches the page during the wait', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.between = '';

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleRelocated(_loc(cfi: before, page: 2));
      await tester.pump();

      expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);

      await _close(tester, reader);
    });

    testWidgets('no check when a newer layout change is waiting; the newer '
        'one checks', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.between = '';

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      await reader.adapter.applySettings(light.copyWith(fontSize: 25));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: before, page: 2));
      await tester.pump();
      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'theme',
        'relayout',
        'display $_cfiA',
      ]);

      reader.adapter.handleRelocated(_loc(cfi: before, page: 2));
      await tester.pump();
      expect(reader.calls.sublist(6), <String>[
        'text $_cfiA $before-end',
        'next',
      ]);

      await _close(tester, reader);
    });

    testWidgets('a colour-only change waiting doesn\'t stop the check, and '
        'goes out after the step', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.between = '';

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      await reader.adapter.applySettings(
        light.copyWith(
          fontSize: 22,
          theme: ReaderThemeKind.sepia,
          themeFollowsApp: false,
        ),
      );
      reader.adapter.handleRelocated(_loc(cfi: before, page: 2));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: after, page: 3));
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA $before-end',
        'next',
        'theme',
      ]);

      await _close(tester, reader);
    });

    testWidgets('a check that throws is reported, steps nothing, and the next '
        'change still goes out', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.betweenError = StateError('no web view');
      final FlutterExceptionHandler? previous = FlutterError.onError;
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      FlutterError.onError = reported.add;
      try {
        await reader.adapter.applySettings(light.copyWith(fontSize: 22));
        await tester.pump();
        reader.adapter.handleRelocated(_loc(cfi: before, page: 2));
        await tester.pump();
      } finally {
        FlutterError.onError = previous;
      }
      expect(reported, hasLength(1));
      expect(reported.single.exception, isA<StateError>());

      await reader.adapter.applySettings(light.copyWith(fontSize: 25));
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA $before-end',
        'theme',
        'relayout',
        'display $_cfiA',
      ]);

      await _close(tester, reader);
    });

    testWidgets('no text from the viewer (null) steps nothing', (
      WidgetTester tester,
    ) async {
      final _Reader reader = await _settledWith(tester, light);
      reader.navigator.between = null;

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();
      reader.adapter.handleRelocated(_loc(cfi: before, page: 2));
      await tester.pump();

      expect(reader.calls, <String>[
        'theme',
        'relayout',
        'display $_cfiA',
        'text $_cfiA $before-end',
      ]);

      await _close(tester, reader);
    });

    testWidgets('when the step\'s page never comes, the next change goes out '
        'after the restore timeout', (WidgetTester tester) async {
      final _Reader reader = await steppedAfterChange(tester);

      await reader.adapter.applySettings(light.copyWith(fontSize: 25));
      await tester.pump(const Duration(seconds: 9));
      expect(reader.calls, hasLength(5));

      await tester.pump(const Duration(seconds: 1));
      expect(reader.calls.sublist(5), <String>[
        'theme',
        'relayout',
        'display $_cfiA',
      ]);

      await _close(tester, reader);
    });

    for (final bool stepped in <bool>[false, true]) {
      final String wait = stepped ? 'the step\'s page' : 'its page';
      testWidgets('dispose while a re-anchor waits for $wait throws nothing '
          'and sends nothing more', (WidgetTester tester) async {
        final _Reader reader = stepped
            ? await steppedAfterChange(tester)
            : await _settledWith(tester, light);
        if (!stepped) {
          await reader.adapter.applySettings(light.copyWith(fontSize: 22));
          await tester.pump();
        }
        await reader.adapter.applySettings(light.copyWith(fontSize: 25));
        await tester.pump();
        final List<String> sent = List<String>.of(reader.calls);

        reader.adapter.dispose();
        await tester.pump(const Duration(seconds: 11));
        reader.adapter.handleRelocated(_loc(cfi: after, page: 3));
        await reader.adapter.applySettings(light.copyWith(fontSize: 28));
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(reader.calls, sent);
      });
    }
  });

  group('unrequested relocations (X13)', () {
    const ReadingSettings light = ReadingSettings(theme: ReaderThemeKind.light);
    // The start of chapter 2, where epub.js lands when the window collapses.
    const String start = 'epubcfi(/6/6!/4/2/1:0)';
    const String page4 = 'epubcfi(/6/6!/4/2/14:0)';

    /// The CFIs of the positions emitted to be saved.
    List<String?> savedCfis(_Reader reader) => <String?>[
      for (final ReaderProgress progress in reader.emitted)
        if (progress.persist) progress.position.cfi,
    ];

    /// A new book on [clock], settled at [_cfiA] on page 3 of chapter 2.
    Future<_Reader> settledOnPage3(
      WidgetTester tester,
      DateTime Function() clock,
    ) async {
      final _Reader reader = _open(null, now: clock);
      reader.adapter.handleRelocated(_loc(cfi: _cfiA, page: 3, progress: 0.3));
      await tester.pump();
      expect(reader.ready, isTrue);
      expect(savedCfis(reader), <String>[_cfiA]);
      return reader;
    }

    testWidgets('a page the viewer moves to by itself is emitted to be shown, '
        'and the saved place stays the page the reader was on', (
      WidgetTester tester,
    ) async {
      final DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = await settledOnPage3(tester, () => time);

      // The window collapses, and epub.js shows the chapter start.
      reader.adapter.handleRelocated(_loc(cfi: start, page: 1, progress: 0.28));
      await tester.pump();

      expect(reader.emitted.last.position.cfi, start);
      expect(reader.emitted.last.persist, isFalse);
      expect(savedCfis(reader), <String>[_cfiA]);

      await _close(tester, reader);
    });

    testWidgets('a swipe that turns nothing licenses no page once 1.5 s have '
        'passed', (WidgetTester tester) async {
      DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = await settledOnPage3(tester, () => time);

      // A drag down to show the bars: it moves, and turns no page.
      reader.adapter.handleTouchDown(0.5, 0.3);
      time = time.add(const Duration(milliseconds: 100));
      reader.adapter.handleTouchUp(0.5, 0.6);
      time = time.add(const Duration(milliseconds: 1501));
      reader.adapter.handleRelocated(_loc(cfi: start, page: 1));
      await tester.pump();

      expect(reader.emitted.last.position.cfi, start);
      expect(reader.emitted.last.persist, isFalse);
      expect(savedCfis(reader), <String>[_cfiA]);

      await _close(tester, reader);
    });

    testWidgets('next and previous save the page they turn to', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = await settledOnPage3(tester, () => time);

      await reader.adapter.next();
      time = time.add(const Duration(milliseconds: 400));
      reader.adapter.handleRelocated(_loc(cfi: page4, page: 4, progress: 0.31));
      await tester.pump();
      await reader.adapter.previous();
      time = time.add(const Duration(milliseconds: 400));
      reader.adapter.handleRelocated(_loc(cfi: _cfiA, page: 3, progress: 0.3));
      await tester.pump();

      expect(savedCfis(reader), <String>[_cfiA, page4, _cfiA]);
      expect(reader.emitted, hasLength(3));

      await _close(tester, reader);
    });

    testWidgets('a swipe saves the page it turns to within 1.5 s of the '
        'touch; a tap or a long press that turns nothing licenses nothing', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = await settledOnPage3(tester, () => time);

      // A swipe: the viewer turns the page, and reports it after the up.
      reader.adapter.handleTouchDown(0.8, 0.5);
      time = time.add(const Duration(milliseconds: 150));
      reader.adapter.handleTouchUp(0.3, 0.5);
      time = time.add(const Duration(milliseconds: 1400));
      reader.adapter.handleRelocated(_loc(cfi: page4, page: 4, progress: 0.31));
      await tester.pump();
      expect(reader.emitted.last.position.cfi, page4);
      expect(reader.emitted.last.persist, isTrue);

      // A tap in the middle, which the shell turns into no page turn.
      reader.adapter.handleTouchDown(0.5, 0.5);
      time = time.add(const Duration(milliseconds: 100));
      reader.adapter.handleTouchUp(0.5, 0.5);
      reader.adapter.handleRelocated(_loc(cfi: start, page: 1));
      await tester.pump();
      expect(reader.taps, hasLength(1));
      expect(reader.emitted.last.position.cfi, start);
      expect(reader.emitted.last.persist, isFalse);

      // A long press, which turns nothing either.
      reader.adapter.handleTouchDown(0.5, 0.5);
      time = time.add(const Duration(milliseconds: 600));
      reader.adapter.handleTouchUp(0.5, 0.5);
      reader.adapter.handleRelocated(_loc(cfi: _cfiA, page: 3));
      await tester.pump();
      expect(reader.emitted.last.persist, isFalse);

      expect(savedCfis(reader), <String>[_cfiA, page4]);

      await _close(tester, reader);
    });

    testWidgets('the page a restore settled on before the locations loaded is '
        'saved when they re-send it', (WidgetTester tester) async {
      final _Reader reader = _open(null, locations: false);
      reader.adapter.handleRelocated(
        _loc(cfi: _cfiA, page: 3, progress: 0, ready: false),
      );
      await tester.pump();
      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty);

      reader.adapter.handleLocationLoaded();
      reader.adapter.handleRelocated(_loc(cfi: _cfiA, page: 3, progress: 0.3));
      await tester.pump();

      expect(reader.emitted.single.position.cfi, _cfiA);
      expect(reader.emitted.single.persist, isTrue);

      await _close(tester, reader);
    });

    testWidgets('a page turned to before the locations loaded is saved when '
        'they re-send it', (WidgetTester tester) async {
      DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = _open(null, now: () => time, locations: false);
      reader.adapter.handleRelocated(
        _loc(cfi: _cfiA, page: 3, progress: 0, ready: false),
      );
      await tester.pump();
      await reader.adapter.next();
      reader.adapter.handleRelocated(
        _loc(cfi: page4, page: 4, progress: 0, ready: false),
      );
      await tester.pump();
      expect(reader.emitted, isEmpty);

      time = time.add(const Duration(seconds: 20));
      reader.adapter.handleLocationLoaded();
      reader.adapter.handleRelocated(_loc(cfi: page4, page: 4, progress: 0.31));
      await tester.pump();

      expect(reader.emitted.single.position.cfi, page4);
      expect(reader.emitted.single.persist, isTrue);

      await _close(tester, reader);
    });

    testWidgets('a repeat of the page on screen is saved and doesn\'t use up '
        'the turn', (WidgetTester tester) async {
      DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = await settledOnPage3(tester, () => time);

      await reader.adapter.next();
      reader.adapter.handleRelocated(_loc(cfi: _cfiA, page: 3, progress: 0.3));
      time = time.add(const Duration(milliseconds: 300));
      reader.adapter.handleRelocated(_loc(cfi: page4, page: 4, progress: 0.31));
      await tester.pump();

      expect(savedCfis(reader), <String>[_cfiA, _cfiA, page4]);
      expect(reader.emitted, hasLength(3));

      await _close(tester, reader);
    });

    testWidgets('a turn on the last page licenses nothing once 1.5 s have '
        'passed', (WidgetTester tester) async {
      const String last = 'epubcfi(/6/20!/4/2/90:0)';
      DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = _open(null, now: () => time);
      reader.adapter.handleRelocated(
        _loc(cfi: last, href: _ch3, page: 9, pages: 9, progress: 1),
      );
      await tester.pump();
      expect(savedCfis(reader), <String>[last]);

      // The book's last page: nothing turns, and nothing is reported.
      await reader.adapter.next();
      time = time.add(const Duration(seconds: 2));
      reader.adapter.handleRelocated(
        _loc(cfi: 'epubcfi(/6/20!/4/2/1:0)', href: _ch3, page: 1, pages: 9),
      );
      await tester.pump();

      expect(reader.emitted.last.persist, isFalse);
      expect(savedCfis(reader), <String>[last]);

      await _close(tester, reader);
    });

    testWidgets('a page an open settled on off its target isn\'t the reader\'s '
        'place: after a tap and 1.5 s, a report of it is only shown', (
      WidgetTester tester,
    ) async {
      DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = _open(
        const ReadingPosition.epub(href: _ch2, progression: 0.5),
        now: () => time,
      );
      reader.adapter.handleRelocated(_loc(page: 1));
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(p2)', page: 2));
      await tester.pump(const Duration(seconds: 11));
      expect(reader.ready, isTrue);
      expect(reader.emitted, isEmpty, reason: 'held: page 2 isn\'t page 5');

      // A tap for the chrome, then the viewer reports the page again.
      reader.adapter.handleTouchDown(0.5, 0.5);
      time = time.add(const Duration(milliseconds: 100));
      reader.adapter.handleTouchUp(0.5, 0.5);
      time = time.add(const Duration(seconds: 2));
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(p2)', page: 2));
      await tester.pump();

      expect(reader.emitted.single.position.cfi, 'epubcfi(p2)');
      expect(reader.emitted.single.persist, isFalse);

      await _close(tester, reader);
    });

    testWidgets('chapters that load late re-send a page the viewer moved to, '
        'still not to be saved', (WidgetTester tester) async {
      final DateTime time = DateTime(2026, 12, 7, 9);
      final _Reader reader = await settledOnPage3(tester, () => time);
      reader.adapter.handleRelocated(_loc(cfi: start, page: 1));
      await tester.pump();

      reader.adapter.handleChaptersLoaded(<EpubChapter>[_chapter('Two', _ch2)]);
      await tester.pump();

      expect(reader.emitted, hasLength(3));
      expect(reader.emitted.last.chapterTitle, 'Two');
      expect(reader.emitted.last.position.cfi, start);
      expect(reader.emitted.last.persist, isFalse);
      expect(savedCfis(reader), <String>[_cfiA]);

      await _close(tester, reader);
    });

    testWidgets('a layout change after the viewer moved by itself keeps the '
        'place the reader chose', (WidgetTester tester) async {
      final _Reader reader = await _settledWith(tester, light);
      // The viewer moves to another page by itself (a resize, say).
      reader.adapter.handleRelocated(_loc(cfi: 'epubcfi(B)', page: 2));
      await tester.pump();
      expect(reader.emitted.last.position.cfi, 'epubcfi(B)');

      await reader.adapter.applySettings(light.copyWith(fontSize: 22));
      await tester.pump();

      expect(reader.calls, <String>['theme', 'relayout', 'display $_cfiA']);

      await _close(tester, reader);
    });
  });

  group('dispose', () {
    testWidgets('stops the restore clock and ignores later callbacks', (
      WidgetTester tester,
    ) async {
      final _Reader reader = _open(null);
      reader.adapter.dispose();

      reader.adapter.handleRelocated(_loc());
      reader.adapter.handleDisplayError();
      reader.adapter.handleTouchDown(0.5, 0.5);
      reader.adapter.handleTouchUp(0.5, 0.5);
      await tester.pump(const Duration(seconds: 11));

      expect(reader.ready, isFalse);
      expect(reader.calls, isEmpty);
      expect(reader.emitted, isEmpty);
    });
  });
}
