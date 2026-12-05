import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:arcana_ebook_reader/reader/text/converted_reader_adapter.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/foundation.dart' show FlutterExceptionHandler;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../shell/fake_reader_adapter.dart';

const Key _renderer = Key('fake-renderer');
const Key _covering = ConvertedReaderAdapter.coveringKey;

/// The inner adapter: a fake whose contents are one entry.
class _Inner extends FakeReaderAdapter {
  @override
  Future<List<ContentsEntry>> contents() async => const <ContentsEntry>[
    ContentsEntry(
      title: 'Chapter 1',
      target: ReadingPosition.epub(cfi: 'cfi-1'),
    ),
  ];
}

ReaderProgress _at(double total) =>
    ReaderProgress(position: ReadingPosition.epub(totalProgression: total));

/// An adapter over fake seams, and what it called them with.
class _Rig {
  _Rig({
    this.format = BookFormat.txt,
    this.initial,
    this.picked = 'windows-1251',
  }) {
    adapter = ConvertedReaderAdapter(
      source: source,
      format: format,
      contentHash: 'abc123',
      converterVersion: 3,
      initial: initial,
      convertedDir: () async {
        dirCalls++;
        return dir;
      },
      ensure:
          (
            File source, {
            required String? contentHash,
            required int? converterVersion,
            required Directory outDir,
          }) {
            ensureCalls.add(<Object?>[
              source,
              contentHash,
              converterVersion,
              outDir,
            ]);
            return ensureDone.future;
          },
      reconvert:
          (File source, {required Directory outDir, required String encoding}) {
            reconvertCalls.add(<Object?>[source, outDir, encoding]);
            return reconvertDone.future;
          },
      epubAdapter: (File epub, ReadingPosition? initial) {
        final _Inner inner = _Inner();
        epubCalls.add(<Object?>[epub.path, initial]);
        inners.add(inner);
        return inner;
      },
      pickEncoding: (BuildContext context) async {
        pickCalls++;
        return picked;
      },
    );
    adapter.progress.listen((ReaderProgress p) => progress.add(p));
    adapter.taps.listen(taps.add);
    adapter.loadErrors.listen(errors.add);
  }

  final BookFormat format;
  final ReadingPosition? initial;
  String? picked;

  final File source = File('/books/book.txt');
  final Directory dir = Directory('/converted');

  late final ConvertedReaderAdapter adapter;

  int dirCalls = 0;
  int pickCalls = 0;
  final Completer<String> ensureDone = Completer<String>();
  Completer<String> reconvertDone = Completer<String>();
  final List<List<Object?>> ensureCalls = <List<Object?>>[];
  final List<List<Object?>> reconvertCalls = <List<Object?>>[];
  final List<List<Object?>> epubCalls = <List<Object?>>[];
  final List<_Inner> inners = <_Inner>[];

  final List<ReaderProgress> progress = <ReaderProgress>[];
  final List<ReaderTap> taps = <ReaderTap>[];
  final List<ReaderLoadError> errors = <ReaderLoadError>[];

  /// The renderer, in an app with the real theme.
  Widget get host => MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Scaffold(
      body: Builder(builder: (BuildContext c) => adapter.buildRenderer(c)),
    ),
  );

  /// Mounts the renderer and finishes the first conversion.
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(host);
    ensureDone.complete('/converted/abc123.epub');
    await _flush(tester);
    await _flush(tester);
  }
}

/// Runs [body] with `FlutterError.onError` capturing what is reported.
Future<List<FlutterErrorDetails>> _capture(Future<void> Function() body) async {
  final FlutterExceptionHandler? previous = FlutterError.onError;
  final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
  FlutterError.onError = reported.add;
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return reported;
}

void main() {
  test('constructing and disposing touches no seam', () {
    final _Rig r = _Rig();
    r.adapter.dispose();
    expect(r.dirCalls, 0);
    expect(r.ensureCalls, isEmpty);
    expect(r.epubCalls, isEmpty);
  });

  group('resolution', () {
    testWidgets('mounting converts once and builds the inner after it', (
      WidgetTester tester,
    ) async {
      const ReadingPosition initial = ReadingPosition.epub(
        totalProgression: 0.1,
      );
      final _Rig r = _Rig(initial: initial);
      await tester.pumpWidget(r.host);
      await _flush(tester);
      expect(r.dirCalls, 1);
      expect(r.ensureCalls, hasLength(1));
      expect(r.ensureCalls.single[0], r.source);
      expect(r.ensureCalls.single[1], 'abc123');
      expect(r.ensureCalls.single[2], 3);
      expect(r.ensureCalls.single[3], same(r.dir));
      expect(r.epubCalls, isEmpty);
      expect(find.byKey(_renderer), findsNothing);

      r.ensureDone.complete('/converted/abc123.epub');
      await _flush(tester);
      expect(r.epubCalls, hasLength(1));
      expect(r.epubCalls.single[0], '/converted/abc123.epub');
      expect(r.epubCalls.single[1], same(initial));
      expect(find.byKey(_renderer), findsOneWidget);
      expect(find.byKey(_covering), findsNothing);

      // Rebuilds don't convert again.
      await tester.pumpWidget(r.host);
      expect(r.ensureCalls, hasLength(1));
      expect(r.inners, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('ready completes with the inner, not with the conversion', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      bool ready = false;
      unawaited(r.adapter.ready.then((_) => ready = true));
      await r.open(tester);
      expect(ready, isFalse);
      r.inners.single.readyCompleter.complete();
      await _flush(tester);
      expect(ready, isTrue);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('a failed conversion reports once and never gets ready', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      bool ready = false;
      unawaited(r.adapter.ready.then((_) => ready = true));
      final List<FlutterErrorDetails> reported = await _capture(() async {
        await tester.pumpWidget(r.host);
        r.ensureDone.completeError(
          const ImportException(ImportErrorKind.corrupt, 'bad'),
        );
        await _flush(tester);
        await _flush(tester);
        expect(await r.adapter.contents(), isEmpty);
      });
      expect(reported, hasLength(1));
      expect(reported.single.library, 'converted reader');
      expect(r.errors, hasLength(1));
      expect(ready, isFalse);
      expect(r.inners, isEmpty);
      expect(find.byKey(_renderer), findsNothing);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('a failing converted folder is the same failure', (
      WidgetTester tester,
    ) async {
      final ConvertedReaderAdapter adapter = ConvertedReaderAdapter(
        source: File('/books/book.txt'),
        format: BookFormat.txt,
        contentHash: null,
        converterVersion: null,
        convertedDir: () async => throw StateError('no storage'),
      );
      final List<ReaderLoadError> errors = <ReaderLoadError>[];
      adapter.loadErrors.listen(errors.add);
      final List<FlutterErrorDetails> reported = await _capture(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (BuildContext c) => adapter.buildRenderer(c),
            ),
          ),
        );
        await _flush(tester);
        await _flush(tester);
      });
      expect(reported, hasLength(1));
      expect(errors, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      adapter.dispose();
    });

    testWidgets('disposing while the conversion is pending creates nothing', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await tester.pumpWidget(r.host);
      await _flush(tester);
      r.adapter.dispose();
      r.ensureDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await _flush(tester);
      expect(r.inners, isEmpty);
      expect(r.errors, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a conversion that fails after dispose is silent', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await tester.pumpWidget(r.host);
      await _flush(tester);
      r.adapter.dispose();
      final List<FlutterErrorDetails> reported = await _capture(() async {
        r.ensureDone.completeError(StateError('late'));
        await _flush(tester);
        await _flush(tester);
      });
      expect(reported, isEmpty);
      expect(r.errors, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('delegation', () {
    testWidgets('events from the inner are forwarded', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await r.open(tester);
      final _Inner inner = r.inners.single;
      inner.emitProgress(_at(0.25));
      inner.emitTap(0.4, 0.6);
      inner.emitLoadError();
      await _flush(tester);
      expect(
        r.progress.map((ReaderProgress p) => p.position.totalProgression),
        [0.25],
      );
      expect(r.taps, hasLength(1));
      expect(r.taps.single.x, 0.4);
      expect(r.taps.single.y, 0.6);
      expect(r.errors, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('goTo, next, previous, settings and contents go to the inner', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      // Nothing to forward to yet: these are no-ops.
      await r.adapter.next();
      await r.adapter.previous();
      await r.adapter.goTo(const ReadingPosition.epub(cfi: 'cfi-0'));

      await r.open(tester);
      final _Inner inner = r.inners.single;
      const ReadingPosition target = ReadingPosition.epub(cfi: 'cfi-9');
      await r.adapter.goTo(target);
      await r.adapter.next();
      await r.adapter.previous();
      const ReadingSettings settings = ReadingSettings(
        theme: ReaderThemeKind.sepia,
      );
      await r.adapter.applySettings(settings);
      expect(inner.goToCalls, <ReadingPosition>[target]);
      expect(inner.nextCalls, 1);
      expect(inner.previousCalls, 1);
      expect(inner.appliedSettings, <ReadingSettings>[settings]);
      final List<ContentsEntry> contents = await r.adapter.contents();
      expect(contents.map((ContentsEntry e) => e.title), <String>['Chapter 1']);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('settings received before the inner exists reach it', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      const ReadingSettings settings = ReadingSettings(
        theme: ReaderThemeKind.dark,
      );
      await r.adapter.applySettings(settings);
      await r.open(tester);
      expect(r.inners.single.appliedSettings, <ReadingSettings>[settings]);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('contents waits for the conversion', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await tester.pumpWidget(r.host);
      List<ContentsEntry>? contents;
      unawaited(r.adapter.contents().then((c) => contents = c));
      await _flush(tester);
      expect(contents, isNull);
      r.ensureDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await _flush(tester);
      expect(contents, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('capabilities are the inner\'s once it exists', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      expect(r.adapter.capabilities.themeCoversPage, isTrue);
      expect(r.adapter.capabilities.controls, ReaderControl.values.toSet());
      await r.open(tester);
      // The fake has no controls.
      expect(r.adapter.capabilities.controls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });
  });

  group('extraActions', () {
    test('TXT and PalmDOC offer Text encoding', () {
      for (final BookFormat format in <BookFormat>[
        BookFormat.txt,
        BookFormat.palmDoc,
      ]) {
        final _Rig r = _Rig(format: format);
        expect(r.adapter.offersTextEncoding, isTrue);
        expect(
          r.adapter.extraActions.map((ReaderAction a) => a.label),
          <String>['Text encoding'],
        );
      }
    });

    test('the other converted formats offer none', () {
      for (final BookFormat format in <BookFormat>[
        BookFormat.kf8,
        BookFormat.mobi7,
        BookFormat.fb2,
        BookFormat.fb2Zip,
      ]) {
        final _Rig r = _Rig(format: format);
        expect(r.adapter.offersTextEncoding, isFalse);
        expect(r.adapter.extraActions, isEmpty);
      }
    });

    test('formats lists the six converted formats', () {
      expect(ConvertedReaderAdapter.formats, <BookFormat>{
        BookFormat.txt,
        BookFormat.kf8,
        BookFormat.mobi7,
        BookFormat.palmDoc,
        BookFormat.fb2,
        BookFormat.fb2Zip,
      });
    });

    testWidgets('selecting the action runs changeEncoding', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await r.open(tester);
      r.adapter.extraActions.single.onSelected();
      await _flush(tester);
      expect(r.pickCalls, 1);
      expect(r.reconvertCalls, hasLength(1));
      r.reconvertDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });
  });

  group('changeEncoding', () {
    testWidgets('converts again and reopens at the same percentage', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await r.open(tester);
      final _Inner old = r.inners.single;
      old.readyCompleter.complete();
      old.emitProgress(_at(0.42));
      await _flush(tester);

      final Future<void> change = r.adapter.changeEncoding();
      await _flush(tester);
      expect(r.pickCalls, 1);
      expect(r.reconvertCalls, hasLength(1));
      expect(r.reconvertCalls.single[0], r.source);
      expect(r.reconvertCalls.single[1], same(r.dir));
      expect(r.reconvertCalls.single[2], 'windows-1251');
      // The old page stays under the covering layer.
      expect(find.byKey(_covering), findsOneWidget);
      expect(find.byKey(_renderer), findsOneWidget);
      expect(old.disposed, isFalse);

      r.reconvertDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await _flush(tester);
      expect(r.inners, hasLength(2));
      final _Inner next = r.inners.last;
      expect(old.disposed, isTrue);
      expect(next.disposed, isFalse);
      final ReadingPosition? initial = r.epubCalls.last[1] as ReadingPosition?;
      expect(initial?.kind, ReadingPositionKind.epub);
      expect(initial?.totalProgression, 0.42);
      expect(find.byKey(_renderer), findsOneWidget);
      expect(find.byKey(_covering), findsOneWidget);

      next.readyCompleter.complete();
      await _flush(tester);
      await _flush(tester);
      expect(find.byKey(_covering), findsNothing);
      await change;

      // Events come from the new inner, once each.
      next.emitProgress(_at(0.5));
      await _flush(tester);
      expect(
        r.progress.map((ReaderProgress p) => p.position.totalProgression),
        <double?>[0.42, 0.5],
      );
      await r.adapter.goTo(const ReadingPosition.epub(cfi: 'x'));
      expect(next.goToCalls, hasLength(1));
      expect(old.goToCalls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
      expect(next.disposed, isTrue);
    });

    testWidgets('settings reach the new inner, and tint the covering layer', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await r.open(tester);
      const ReadingSettings settings = ReadingSettings(
        theme: ReaderThemeKind.dark,
      );
      await r.adapter.applySettings(settings);
      unawaited(r.adapter.changeEncoding());
      await _flush(tester);
      final ColoredBox covering = tester.widget<ColoredBox>(
        find.byKey(_covering),
      );
      expect(covering.color, const ReaderPalettes().dark.page);
      r.reconvertDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await _flush(tester);
      expect(r.inners.last.appliedSettings, <ReadingSettings>[settings]);
      r.inners.last.readyCompleter.complete();
      await _flush(tester);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('with no position yet it reopens at the saved one', (
      WidgetTester tester,
    ) async {
      const ReadingPosition saved = ReadingPosition.epub(totalProgression: 0.3);
      final _Rig r = _Rig(initial: saved);
      await r.open(tester);
      unawaited(r.adapter.changeEncoding());
      await _flush(tester);
      r.reconvertDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await _flush(tester);
      final ReadingPosition? initial = r.epubCalls.last[1] as ReadingPosition?;
      expect(initial?.totalProgression, 0.3);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('cancelling the picker changes nothing', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig(picked: null);
      await r.open(tester);
      await r.adapter.changeEncoding();
      await _flush(tester);
      expect(r.pickCalls, 1);
      expect(r.reconvertCalls, isEmpty);
      expect(r.inners, hasLength(1));
      expect(r.inners.single.disposed, isFalse);
      expect(find.byKey(_covering), findsNothing);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('a failed conversion keeps the old inner and says so', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await r.open(tester);
      final _Inner old = r.inners.single;
      final List<FlutterErrorDetails> reported = await _capture(() async {
        final Future<void> change = r.adapter.changeEncoding();
        await _flush(tester);
        expect(find.byKey(_covering), findsOneWidget);
        r.reconvertDone.completeError(
          const ImportException(ImportErrorKind.io, 'disk full'),
        );
        await _flush(tester);
        await _flush(tester);
        await change;
      });
      expect(reported, hasLength(1));
      expect(reported.single.library, 'converted reader');
      expect(r.inners, hasLength(1));
      expect(old.disposed, isFalse);
      expect(find.byKey(_covering), findsNothing);
      expect(find.byKey(_renderer), findsOneWidget);
      expect(find.text("Couldn't change the text encoding."), findsOneWidget);

      // Still forwarded, and a later change is possible.
      old.emitProgress(_at(0.7));
      await _flush(tester);
      expect(r.progress, hasLength(1));
      r.reconvertDone = Completer<String>();
      unawaited(r.adapter.changeEncoding());
      await _flush(tester);
      expect(r.reconvertCalls, hasLength(2));
      r.reconvertDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    testWidgets('a second change while one runs is ignored', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await r.open(tester);
      final Future<void> first = r.adapter.changeEncoding();
      await _flush(tester);
      await r.adapter.changeEncoding();
      await _flush(tester);
      expect(r.pickCalls, 1);
      expect(r.reconvertCalls, hasLength(1));
      r.reconvertDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await _flush(tester);
      await first;
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
    });

    test('with no renderer or inner it does nothing', () async {
      final _Rig r = _Rig();
      await r.adapter.changeEncoding();
      expect(r.pickCalls, 0);
      expect(r.reconvertCalls, isEmpty);
    });

    testWidgets('disposing while the conversion runs installs nothing', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await r.open(tester);
      final _Inner old = r.inners.single;
      final Future<void> change = r.adapter.changeEncoding();
      await _flush(tester);
      r.adapter.dispose();
      expect(old.disposed, isTrue);
      r.reconvertDone.complete('/converted/abc123.epub');
      await _flush(tester);
      await _flush(tester);
      await change;
      expect(r.inners, hasLength(1));
      expect(r.progress, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('disposing while the picker is open converts nothing', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      final Completer<String?> pick = Completer<String?>();
      final ConvertedReaderAdapter adapter = ConvertedReaderAdapter(
        source: r.source,
        format: BookFormat.txt,
        contentHash: null,
        converterVersion: null,
        convertedDir: () async => r.dir,
        ensure: (
          File source, {
          required String? contentHash,
          required int? converterVersion,
          required Directory outDir,
        }) async => '/converted/x.epub',
        reconvert:
            (
              File source, {
              required Directory outDir,
              required String encoding,
            }) async {
              r.reconvertCalls.add(<Object?>[source, outDir, encoding]);
              return '/converted/x.epub';
            },
        epubAdapter: (File epub, ReadingPosition? initial) => _Inner(),
        pickEncoding: (BuildContext context) => pick.future,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(builder: (BuildContext c) => adapter.buildRenderer(c)),
        ),
      );
      await _flush(tester);
      await _flush(tester);
      final Future<void> change = adapter.changeEncoding();
      await _flush(tester);
      adapter.dispose();
      pick.complete('gbk');
      await _flush(tester);
      await change;
      expect(r.reconvertCalls, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('dispose', () {
    testWidgets('disposes the inner, and a second dispose is safe', (
      WidgetTester tester,
    ) async {
      final _Rig r = _Rig();
      await r.open(tester);
      await tester.pumpWidget(const SizedBox());
      r.adapter.dispose();
      expect(r.inners.single.disposed, isTrue);
      r.adapter.dispose();
      expect(await r.adapter.contents(), isEmpty);
    });
  });
}

/// Pumps twice: the adapter's work takes a few microtasks after a pump's.
Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}
