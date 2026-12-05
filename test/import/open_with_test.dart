import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/database/database.dart' as db;
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/import/open_with.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Book _book(String id, {String lastReadLocator = ''}) => Book(
  id: id,
  title: id,
  author: 'Author',
  addedDate: DateTime(2026, 12, 5),
  isFavorite: 0,
  filePath: id,
  fileType: 'epub',
  fileSize: 1,
  lastReadLocator: lastReadLocator,
  coverImageData: const <int>[],
);

Map<String, Object?> _message(
  String name, {
  String? path,
  String? mimeType = 'application/epub+zip',
  String? error,
}) => {
  'path': path ?? (error == null ? '/cache/open_with/1/$name' : null),
  'name': name,
  'mimeType': mimeType,
  'error': error,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel(openWithChannelName);

  late db.AppDatabase database;
  late Directory root;
  late Directory booksDir;
  late Directory convertedDir;
  late GlobalKey<NavigatorState> key;

  /// What the fakes saw, in order.
  late List<String> imported;
  late List<Book> opened;
  late List<bool> openedAtFirstRoute;
  late List<String> deleted;
  late List<String> asked;

  setUp(() async {
    database = db.AppDatabase.forTesting(NativeDatabase.memory());
    await DatabaseService.initialize(database);
    root = await Directory.systemTemp.createTemp('open_with_test');
    booksDir = Directory(p.join(root.path, 'books'));
    convertedDir = Directory(p.join(root.path, 'converted'));
    key = GlobalKey<NavigatorState>();
    imported = [];
    opened = [];
    openedAtFirstRoute = [];
    deleted = [];
    asked = [];
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await database.close();
    await root.delete(recursive: true);
  });

  final loader = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_FullScreenLoader',
  );

  Future<void> pumpApp(WidgetTester tester) => tester.pumpWidget(
    ScreenUtilInit(
      designSize: const Size(750, 1334),
      builder: (_, _) => MaterialApp(
        navigatorKey: key,
        theme: buildTheme(Brightness.light),
        home: const Scaffold(body: Text('home')),
      ),
    ),
  );

  OpenWithHandler handler({
    Future<ImportOutcome> Function(String path, {required String fileName})?
    importFile,
    Future<DbResult<Book>> Function(String id)? getBook,
  }) => OpenWithHandler(
    importFile:
        importFile ??
        (path, {required fileName}) async {
          imported.add(fileName);
          return ImportAdded(fileName, _book(fileName));
        },
    getBook: getBook ?? (id) async => DbOk(_book(id)),
    open: (book) async {
      opened.add(book);
      openedAtFirstRoute.add(!key.currentState!.canPop());
    },
    navigator: () => key.currentState,
    deleteCopy: (path) async {
      deleted.add(path);
    },
  );

  /// Starts [startOpenWith] and lets the first frame pass, so it goes on.
  Future<void> start(WidgetTester tester, OpenWithHandler h) async {
    final started = startOpenWith(channel: channel, handler: h);
    await tester.pump();
    await started;
  }

  /// Delivers a Kotlin-to-Dart `openFile` message.
  void deliver(Map<String, Object?> map) {
    messenger.handlePlatformMessage(
      openWithChannelName,
      const StandardMethodCodec().encodeMethodCall(MethodCall('openFile', map)),
      (_) {},
    );
  }

  /// Answers every Dart-to-Kotlin call, and records the method names.
  void answerInitial(Object? answer) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call.method);
      return answer;
    });
  }

  testWidgets(
    'AC3: a binary file sent as an EPUB adds nothing and is cleaned up',
    (tester) async {
      await pumpApp(tester);
      final cacheFolder = Directory(
        p.join(root.path, 'cache', 'open_with', '42'),
      )..createSync(recursive: true);
      final copy = File(p.join(cacheFolder.path, 'garbage.epub'))
        ..writeAsBytesSync(List.generate(600, (i) => (i * 131 + 7) % 251));
      final service = ImportService(
        booksDir: booksDir,
        convertedDir: convertedDir,
      );
      final h = OpenWithHandler(
        importFile: service.importFile,
        navigator: () => key.currentState,
        open: (book) async => opened.add(book),
      );

      await tester.runAsync(
        () => h.handle(
          OpenWithFile.fromMap(
            _message(
              'garbage.epub',
              path: copy.path,
              mimeType: 'application/epub+zip',
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text("garbage.epub couldn't be read"), findsOneWidget);
      expect(opened, isEmpty);
      final rows = await tester.runAsync(DatabaseService.getAllBooks);
      expect((rows! as DbOk<List<Book>>).value, isEmpty);
      expect(booksDir.existsSync() ? booksDir.listSync() : const [], isEmpty);
      expect(copy.existsSync(), isFalse);
      expect(cacheFolder.existsSync(), isFalse);
    },
  );

  testWidgets('an added book opens at the first route', (tester) async {
    await pumpApp(tester);
    unawaited(
      key.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Text('other')),
      ),
    );
    await tester.pumpAndSettle();
    expect(key.currentState!.canPop(), isTrue);

    final h = handler();
    await h.handle(OpenWithFile.fromMap(_message('new.epub')));

    expect(imported, ['new.epub']);
    expect(opened.map((b) => b.id), ['new.epub']);
    expect(openedAtFirstRoute, [true]);
    expect(deleted, ['/cache/open_with/1/new.epub']);
  });

  testWidgets('a duplicate opens the existing book at its saved position', (
    tester,
  ) async {
    await pumpApp(tester);
    final existing = _book('existing', lastReadLocator: '{"saved":"here"}');
    String? fetchedId;
    final h = handler(
      importFile: (path, {required fileName}) async =>
          ImportDuplicate(fileName, 'existing'),
      getBook: (id) async {
        fetchedId = id;
        return DbOk(existing);
      },
    );

    await h.handle(OpenWithFile.fromMap(_message('again.epub')));

    expect(fetchedId, 'existing');
    expect(opened, hasLength(1));
    expect(opened.single.id, 'existing');
    expect(opened.single.lastReadLocator, '{"saved":"here"}');
    expect(deleted, hasLength(1));
  });

  testWidgets('a duplicate with no id says it is already in the library', (
    tester,
  ) async {
    await pumpApp(tester);
    final h = handler(
      importFile: (path, {required fileName}) async =>
          ImportDuplicate(fileName, null),
    );

    await h.handle(OpenWithFile.fromMap(_message('again.epub')));
    await tester.pump();

    expect(find.text('again.epub is already in your library'), findsOneWidget);
    expect(opened, isEmpty);
    expect(deleted, hasLength(1));
  });

  testWidgets('a duplicate whose book cannot be fetched says the same', (
    tester,
  ) async {
    await pumpApp(tester);
    final h = handler(
      importFile: (path, {required fileName}) async =>
          ImportDuplicate(fileName, 'gone'),
      getBook: (id) async => const DbFailure(DbFailureReason.notFound),
    );

    await h.handle(OpenWithFile.fromMap(_message('again.epub')));
    await tester.pump();

    expect(find.text('again.epub is already in your library'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('a failed import shows its headline and nothing else', (
    tester,
  ) async {
    await pumpApp(tester);
    final h = handler(
      importFile: (path, {required fileName}) async =>
          ImportFailed(fileName, ImportProblem.protected, 'DRM'),
    );

    await h.handle(OpenWithFile.fromMap(_message('locked.epub')));
    await tester.pump();

    expect(find.text('locked.epub is protected'), findsOneWidget);
    expect(find.text('DRM'), findsNothing);
    expect(opened, isEmpty);
    expect(deleted, hasLength(1));
  });

  testWidgets('a failed copy shows the E2 headline and imports nothing', (
    tester,
  ) async {
    await pumpApp(tester);
    final h = handler(
      importFile: (path, {required fileName}) async {
        imported.add(fileName);
        throw StateError('must not be called');
      },
    );

    await h.handle(
      OpenWithFile.fromMap(_message('bad.epub', error: 'Permission denied')),
    );
    await tester.pump();

    expect(find.text("bad.epub couldn't be read"), findsOneWidget);
    expect(imported, isEmpty);
    expect(opened, isEmpty);
    expect(deleted, isEmpty);
  });

  testWidgets('a slow import shows the loader, then opens the book', (
    tester,
  ) async {
    await pumpApp(tester);
    unawaited(
      key.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Text('other')),
      ),
    );
    await tester.pumpAndSettle();
    final gate = Completer<ImportOutcome>();
    final h = handler(importFile: (path, {required fileName}) => gate.future);

    final done = h.handle(OpenWithFile.fromMap(_message('slow.epub')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(loader, findsOneWidget);
    expect(opened, isEmpty);

    gate.complete(ImportAdded('slow.epub', _book('slow.epub')));
    await done;
    await tester.pumpAndSettle();

    expect(loader, findsNothing);
    expect(opened.map((b) => b.id), ['slow.epub']);
    expect(openedAtFirstRoute, [true]);
    expect(deleted, hasLength(1));
  });

  testWidgets('a slow import that fails drops the loader, then says why', (
    tester,
  ) async {
    await pumpApp(tester);
    final gate = Completer<ImportOutcome>();
    final h = handler(importFile: (path, {required fileName}) => gate.future);

    final done = h.handle(OpenWithFile.fromMap(_message('locked.epub')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(loader, findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    gate.complete(ImportFailed('locked.epub', ImportProblem.protected, 'DRM'));
    await done;
    await tester.pumpAndSettle();

    expect(loader, findsNothing);
    expect(find.text('locked.epub is protected'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('a duplicate keeps the loader up through the fetch', (
    tester,
  ) async {
    await pumpApp(tester);
    final importGate = Completer<ImportOutcome>();
    final fetchGate = Completer<DbResult<Book>>();
    final h = handler(
      importFile: (path, {required fileName}) => importGate.future,
      getBook: (id) => fetchGate.future,
    );

    final done = h.handle(OpenWithFile.fromMap(_message('again.epub')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(loader, findsOneWidget);

    importGate.complete(ImportDuplicate('again.epub', 'existing'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(loader, findsOneWidget);
    expect(opened, isEmpty);

    fetchGate.complete(DbOk(_book('existing')));
    await done;
    await tester.pumpAndSettle();

    expect(loader, findsNothing);
    expect(opened.map((b) => b.id), ['existing']);
  });

  testWidgets('with no navigator the import still runs, without a loader', (
    tester,
  ) async {
    await pumpApp(tester);
    final h = OpenWithHandler(
      importFile: (path, {required fileName}) async {
        imported.add(fileName);
        return ImportAdded(fileName, _book(fileName));
      },
      open: (book) async => opened.add(book),
      navigator: () => null,
      deleteCopy: (path) async => deleted.add(path),
    );

    await h.handle(OpenWithFile.fromMap(_message('bare.epub')));

    expect(imported, ['bare.epub']);
    expect(loader, findsNothing);
    expect(deleted, hasLength(1));
  });

  testWidgets('a failed copy shows no loader', (tester) async {
    await pumpApp(tester);
    final h = handler();

    final done = h.handle(
      OpenWithFile.fromMap(_message('bad.epub', error: 'Permission denied')),
    );
    await tester.pump();
    expect(loader, findsNothing);
    await done;
  });

  testWidgets('a malformed message is reported, not thrown', (tester) async {
    await pumpApp(tester);
    final h = handler();

    await h.handle(OpenWithFile.fromMap('not a map'));
    await tester.pump();

    expect(find.text("This file couldn't be read"), findsOneWidget);
    expect(imported, isEmpty);
  });

  testWidgets('cold start: the initial file is handled', (tester) async {
    await pumpApp(tester);
    answerInitial(_message('cold.epub'));

    await start(tester, handler());
    await tester.pump();

    expect(asked, ['getInitialFile']);
    expect(imported, ['cold.epub']);
    expect(opened.map((b) => b.id), ['cold.epub']);
  });

  testWidgets('cold start with no initial file does nothing', (tester) async {
    await pumpApp(tester);
    answerInitial(null);

    await start(tester, handler());
    await tester.pump();

    expect(imported, isEmpty);
    expect(opened, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('warm start: an openFile message is handled', (tester) async {
    await pumpApp(tester);
    answerInitial(null);
    await start(tester, handler());

    deliver(_message('warm.epub'));
    await tester.pump();

    expect(imported, ['warm.epub']);
    expect(opened.map((b) => b.id), ['warm.epub']);
  });

  testWidgets('with no platform side, start completes without throwing', (
    tester,
  ) async {
    await pumpApp(tester);
    // Without a platform side the channel answers with MissingPluginException.
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw MissingPluginException();
    });

    await start(tester, handler());

    expect(imported, isEmpty);
  });

  testWidgets('a platform error is swallowed', (tester) async {
    await pumpApp(tester);
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });

    await start(tester, handler());

    expect(imported, isEmpty);
  });

  testWidgets('two files arrive back to back and are handled in order', (
    tester,
  ) async {
    await pumpApp(tester);
    answerInitial(null);
    final gates = <Completer<ImportOutcome>>[];
    final h = handler(
      importFile: (path, {required fileName}) {
        imported.add(fileName);
        final gate = Completer<ImportOutcome>();
        gates.add(gate);
        return gate.future;
      },
    );
    await start(tester, h);

    deliver(_message('first.epub'));
    deliver(_message('second.epub'));
    await tester.pump();

    expect(imported, ['first.epub']);

    gates[0].complete(ImportAdded('first.epub', _book('first.epub')));
    await tester.pump();
    expect(imported, ['first.epub', 'second.epub']);
    expect(opened.map((b) => b.id), ['first.epub']);

    gates[1].complete(ImportAdded('second.epub', _book('second.epub')));
    await tester.pump();
    expect(opened.map((b) => b.id), ['first.epub', 'second.epub']);
  });
}
