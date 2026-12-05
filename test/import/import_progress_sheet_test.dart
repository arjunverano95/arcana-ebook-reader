import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:arcana_ebook_reader/widgets/import_progress_sheet.dart';
import 'package:arcana_ebook_reader/widgets/loading_overlay.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// An import service whose every call waits on a gate the test opens.
class _GatedService extends ImportService {
  _GatedService()
    : super(
        booksDir: Directory('unused_books'),
        convertedDir: Directory('unused_converted'),
      );

  /// The file names of each call, in call order.
  final List<List<String>> calls = [];
  final List<Completer<ImportOutcome>> gates = [];

  @override
  Future<List<ImportOutcome>> importPicked(List<PlatformFile> files) {
    calls.add([for (final f in files) f.name]);
    final gate = Completer<ImportOutcome>();
    gates.add(gate);
    return gate.future.then((outcome) => [outcome]);
  }
}

/// PlatformFile has no public constructor in file_picker 13, so the test
/// supplies the file-backed subset that the import reads: a name and a path.
base class _PickedFile extends PlatformFile {
  _PickedFile(this.name, this._file);

  final File _file;

  @override
  final String name;

  @override
  Uri get uri => _file.uri;

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => _file.lengthSync();

  @override
  Future<int?> length() => _file.length();

  @override
  Future<Uint8List> readAsBytes() => _file.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() =>
      _file.openRead().map(Uint8List.fromList);
}

/// A picked file the gated service never reads, so it need not exist.
PlatformFile _picked(String name) => _PickedFile(name, File('picked_$name'));

Book _book(String name) => Book(
  id: name,
  title: name,
  author: 'Author',
  addedDate: DateTime(2026, 12, 5),
  isFavorite: 0,
  filePath: name,
  fileType: 'epub',
  fileSize: 1,
  lastReadLocator: '',
  coverImageData: const <int>[],
);

ImportOutcome _added(String name) => ImportAdded(name, _book(name));

ImportOutcome _duplicate(String name) => ImportDuplicate(name, 'id');

ImportOutcome _failed(String name) =>
    ImportFailed(name, ImportProblem.unreadable, 'the reason');

void main() {
  late GlobalKey<NavigatorState> key;
  late BuildContext homeContext;
  late Bookstore store;
  late _GatedService service;
  late List<Book> opened;

  final sheet = find.byType(ImportProgressSheet);
  final loader = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_FullScreenLoader',
  );
  const summaryLine =
      "1 added · 1 already in your library · 1 couldn't be imported";

  setUp(() {
    key = GlobalKey<NavigatorState>();
    store = Bookstore();
    service = _GatedService();
    opened = [];
  });

  Future<void> open(Book book) async => opened.add(book);

  Future<void> pumpApp(WidgetTester tester, {bool screenUtil = false}) async {
    final app = MaterialApp(
      navigatorKey: key,
      theme: buildTheme(Brightness.light),
      home: Builder(
        builder: (ctx) {
          homeContext = ctx;
          return const Scaffold(body: Text('home'));
        },
      ),
    );
    await tester.pumpWidget(
      screenUtil
          ? ScreenUtilInit(
              designSize: const Size(750, 1334),
              builder: (_, _) => app,
            )
          : app,
    );
  }

  /// Starts an import and records whether it has returned yet.
  ({Future<List<ImportOutcome>> future, bool Function() finished}) start(
    List<String> names,
  ) {
    var finished = false;
    final future = importWithProgress(
      navigator: key.currentState!,
      store: store,
      service: service,
      files: [for (final n in names) _picked(n)],
      open: open,
    );
    unawaited(future.then((_) => finished = true));
    return (future: future, finished: () => finished);
  }

  testWidgets('several files show progress, then the summary, and stay put', (
    tester,
  ) async {
    await pumpApp(tester);
    final run = start(['a.epub', 'b.epub', 'bad.epub']);
    await tester.pumpAndSettle();

    expect(sheet, findsOneWidget);
    expect(find.text('Importing 1 of 3'), findsOneWidget);
    expect(find.text('a.epub'), findsOneWidget);
    expect(find.text('Done'), findsNothing);

    service.gates[0].complete(_added('a.epub'));
    await tester.pumpAndSettle();
    expect(find.text('Importing 2 of 3'), findsOneWidget);
    expect(find.text('b.epub'), findsOneWidget);

    service.gates[1].complete(_duplicate('b.epub'));
    await tester.pumpAndSettle();
    expect(find.text('Importing 3 of 3'), findsOneWidget);
    expect(find.text('bad.epub'), findsOneWidget);

    service.gates[2].complete(_failed('bad.epub'));
    await tester.pumpAndSettle();

    expect(find.text(summaryLine), findsOneWidget);
    expect(find.text("bad.epub couldn't be read"), findsOneWidget);
    expect(find.text('the reason'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(opened, isEmpty);
    expect(run.finished(), isTrue);
    expect(await run.future, hasLength(3));
    expect(sheet, findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.text('home'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('one added file closes the sheet and opens the book', (
    tester,
  ) async {
    await pumpApp(tester);
    final run = start(['one.epub']);
    await tester.pumpAndSettle();
    expect(find.text('Importing 1 of 1'), findsOneWidget);

    service.gates[0].complete(_added('one.epub'));
    await tester.pumpAndSettle();

    expect(sheet, findsNothing);
    expect(opened.map((b) => b.id), ['one.epub']);
    expect(find.textContaining('added'), findsNothing);
    expect(await run.future, hasLength(1));
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('one failed file keeps the summary with its reason', (
    tester,
  ) async {
    await pumpApp(tester);
    start(['bad.epub']);
    await tester.pumpAndSettle();

    service.gates[0].complete(_failed('bad.epub'));
    await tester.pumpAndSettle();

    expect(sheet, findsOneWidget);
    expect(
      find.text("0 added · 0 already in your library · 1 couldn't be imported"),
      findsOneWidget,
    );
    expect(find.text("bad.epub couldn't be read"), findsOneWidget);
    expect(find.text('the reason'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('system back mid-import neither stops it nor pops a page', (
    tester,
  ) async {
    await pumpApp(tester);
    key.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('library')),
      ),
    );
    await tester.pumpAndSettle();
    final run = start(['a.epub', 'b.epub', 'bad.epub']);
    await tester.pumpAndSettle();
    expect(find.text('Importing 1 of 3'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(sheet, findsOneWidget);
    expect(find.text('Importing 1 of 3'), findsOneWidget);
    expect(find.text('library'), findsOneWidget);
    expect(service.calls, [
      ['a.epub'],
    ]);
    expect(service.gates[0].isCompleted, isFalse);
    expect(store.isImporting, isTrue);

    service.gates[0].complete(_added('a.epub'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    service.gates[1].complete(_duplicate('b.epub'));
    await tester.pumpAndSettle();
    service.gates[2].complete(_failed('bad.epub'));
    await tester.pumpAndSettle();

    expect(service.calls, [
      ['a.epub'],
      ['b.epub'],
      ['bad.epub'],
    ]);
    expect(find.text(summaryLine), findsOneWidget);
    expect(await run.future, hasLength(3));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.text('library'), findsOneWidget);
    expect(find.text('home'), findsNothing);
  });

  testWidgets('under the loading overlay the summary outlives the loader', (
    tester,
  ) async {
    await pumpApp(tester, screenUtil: true);
    final done = LoadingOverlay.of(homeContext).during(
      importWithProgress(
        navigator: key.currentState!,
        store: store,
        service: service,
        files: [_picked('a.epub'), _picked('b.epub'), _picked('bad.epub')],
        open: open,
      ),
    );
    var finished = false;
    unawaited(done.then((_) => finished = true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(loader, findsOneWidget);
    expect(sheet, findsOneWidget);

    service.gates[0].complete(_added('a.epub'));
    await tester.pump();
    service.gates[1].complete(_duplicate('b.epub'));
    await tester.pump();
    service.gates[2].complete(_failed('bad.epub'));
    await tester.pumpAndSettle();

    expect(finished, isTrue);
    expect(loader, findsNothing);
    expect(sheet, findsOneWidget);
    expect(find.text(summaryLine), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets(
    'a second import while one runs returns empty and shows nothing',
    (tester) async {
      await pumpApp(tester);
      start(['a.epub']);
      await tester.pumpAndSettle();
      expect(store.isImporting, isTrue);

      final second = await importWithProgress(
        navigator: key.currentState!,
        store: store,
        service: service,
        files: [_picked('x.epub')],
        open: open,
      );
      await tester.pumpAndSettle();

      expect(second, isEmpty);
      expect(sheet, findsOneWidget);
      expect(service.calls, [
        ['a.epub'],
      ]);

      service.gates[0].complete(_duplicate('a.epub'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('twenty failures scroll inside the sheet and keep Done in view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester);
    final names = [for (var i = 0; i < 20; i++) 'bad${i + 1}.epub'];
    start(names);
    await tester.pumpAndSettle();
    for (var i = 0; i < names.length; i++) {
      service.gates[i].complete(_failed(names[i]));
      await tester.pumpAndSettle();
    }

    expect(tester.takeException(), isNull);
    expect(
      find.text(
        "0 added · 0 already in your library · 20 couldn't be imported",
      ),
      findsOneWidget,
    );
    expect(find.text('Done'), findsOneWidget);
    expect(
      tester.getSize(find.byType(ImportProgressSheet)).height,
      lessThanOrEqualTo(1200 * 0.8),
    );
    expect(tester.getBottomLeft(find.text('Done')).dy, lessThan(1200));
  });

  testWidgets('no files returns empty and shows nothing', (tester) async {
    await pumpApp(tester);
    final outcomes = await importWithProgress(
      navigator: key.currentState!,
      store: store,
      service: service,
      files: const [],
      open: open,
    );
    await tester.pumpAndSettle();
    expect(outcomes, isEmpty);
    expect(sheet, findsNothing);
  });
}
