import 'dart:async';
import 'dart:io';

import 'package:arcana_ebook_reader/database/database.dart' as db;
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';
import 'package:path/path.dart' as p;

/// Records the SQL of every select that reaches the executor.
class _StatementCounter extends QueryInterceptor {
  final List<String> selects = [];

  /// Selects on `books` that carry no WHERE: a full reload.
  List<String> get fullBookSelects => selects
      .where((s) => s.contains('FROM "books"') && !s.contains('WHERE'))
      .toList();

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add(statement);
    return super.runSelect(executor, statement, args);
  }
}

/// An import service whose every call waits on a gate the test opens.
class _GatedService extends ImportService {
  _GatedService(Directory dir)
    : super(
        booksDir: Directory(p.join(dir.path, 'books')),
        convertedDir: Directory(p.join(dir.path, 'converted')),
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

ImportOutcome _outcome(String name) => ImportDuplicate(name, null);

void main() {
  late db.AppDatabase database;
  late _StatementCounter counter;
  late Bookstore store;
  late Directory dir;

  setUp(() async {
    counter = _StatementCounter();
    database = db.AppDatabase.forTesting(
      NativeDatabase.memory().interceptWith(counter),
    );
    await DatabaseService.initialize(database);
    store = Bookstore();
    dir = Directory.systemTemp.createTempSync('import_state_test');
  });

  tearDown(() async {
    await database.close();
    dir.deleteSync(recursive: true);
  });

  test(
    'the counts move per file and the outcomes grow in pick order',
    () async {
      final service = _GatedService(dir);
      final files = [_picked('a.txt'), _picked('b.txt'), _picked('c.txt')];
      expect(store.isImporting, isFalse);

      final result = store.importFiles(files, service);
      expect(store.isImporting, isTrue);
      expect(store.importTotal, 3);
      expect(store.importDone, 0);
      expect(store.importCurrentFile, 'a.txt');
      expect(store.importOutcomes, isEmpty);

      await pumpEventQueue();
      expect(service.calls, [
        ['a.txt'],
      ]);

      final first = _outcome('a.txt');
      service.gates[0].complete(first);
      await pumpEventQueue();
      expect(store.isImporting, isTrue);
      expect(store.importDone, 1);
      expect(store.importTotal, 3);
      expect(store.importCurrentFile, 'b.txt');
      expect(store.importOutcomes, [first]);

      final second = _outcome('b.txt');
      service.gates[1].complete(second);
      await pumpEventQueue();
      expect(store.importDone, 2);
      expect(store.importCurrentFile, 'c.txt');
      expect(store.importOutcomes, [first, second]);

      final third = _outcome('c.txt');
      service.gates[2].complete(third);
      final returned = await result;

      expect(store.isImporting, isFalse);
      expect(store.importCurrentFile, isNull);
      expect(store.importDone, 3);
      expect(store.importTotal, 3);
      expect(store.importOutcomes, [first, second, third]);
      expect(returned, store.importOutcomes);
      expect(service.calls, [
        ['a.txt'],
        ['b.txt'],
        ['c.txt'],
      ]);
    },
  );

  test('isImporting is true once and false once over one import', () async {
    final service = _GatedService(dir);
    final seen = <bool>[];
    final dispose = reaction((_) => store.isImporting, seen.add);

    final result = store.importFiles([
      _picked('a.txt'),
      _picked('b.txt'),
    ], service);
    await pumpEventQueue();
    service.gates[0].complete(_outcome('a.txt'));
    await pumpEventQueue();
    service.gates[1].complete(_outcome('b.txt'));
    await result;
    dispose();

    expect(seen, [true, false]);
  });

  test(
    'a second import while one runs is refused and changes nothing',
    () async {
      final service = _GatedService(dir);
      final result = store.importFiles([
        _picked('a.txt'),
        _picked('b.txt'),
      ], service);
      await pumpEventQueue();
      final first = _outcome('a.txt');
      service.gates[0].complete(first);
      await pumpEventQueue();

      final refused = await store.importFiles([_picked('x.txt')], service);

      expect(refused, isEmpty);
      expect(store.isImporting, isTrue);
      expect(store.importTotal, 2);
      expect(store.importDone, 1);
      expect(store.importOutcomes, [first]);
      expect(service.calls, [
        ['a.txt'],
        ['b.txt'],
      ]);

      service.gates[1].complete(_outcome('b.txt'));
      expect(await result, hasLength(2));
      expect(store.isImporting, isFalse);
    },
  );

  test('an empty pick returns empty and changes nothing', () async {
    final service = _GatedService(dir);

    final result = await store.importFiles(const [], service);

    expect(result, isEmpty);
    expect(store.isImporting, isFalse);
    expect(store.importTotal, 0);
    expect(store.importDone, 0);
    expect(store.importCurrentFile, isNull);
    expect(store.importOutcomes, isEmpty);
    expect(service.calls, isEmpty);
  });

  test('the next import resets the counts and the outcomes', () async {
    final service = _GatedService(dir);

    final firstRun = store.importFiles([
      _picked('a.txt'),
      _picked('b.txt'),
    ], service);
    await pumpEventQueue();
    service.gates[0].complete(_outcome('a.txt'));
    await pumpEventQueue();
    service.gates[1].complete(_outcome('b.txt'));
    await firstRun;
    expect(store.importOutcomes, hasLength(2));
    expect(store.importDone, 2);
    expect(store.importTotal, 2);

    final secondRun = store.importFiles([_picked('c.txt')], service);
    expect(store.isImporting, isTrue);
    expect(store.importTotal, 1);
    expect(store.importDone, 0);
    expect(store.importOutcomes, isEmpty);
    expect(store.importCurrentFile, 'c.txt');

    await pumpEventQueue();
    final third = _outcome('c.txt');
    service.gates[2].complete(third);
    expect(await secondRun, [third]);
    expect(store.importDone, 1);
    expect(store.importTotal, 1);
  });

  test('imported books reach books one by one, with no full reload', () async {
    final source = Directory(p.join(dir.path, 'source'))..createSync();
    final one = File(p.join(source.path, 'one.txt'))
      ..writeAsStringSync('Chapter one\n\nIt was a bright cold day.');
    final two = File(p.join(source.path, 'two.txt'))
      ..writeAsStringSync('Chapter two\n\nThe clocks were striking thirteen.');
    final service = ImportService(
      booksDir: Directory(p.join(dir.path, 'books')),
      convertedDir: Directory(p.join(dir.path, 'converted')),
      addBook: store.addBook,
    );
    expect(store.books, isEmpty);
    counter.selects.clear();

    final outcomes = await store.importFiles([
      _PickedFile('one.txt', one),
      _PickedFile('two.txt', two),
    ], service);

    expect(outcomes, [isA<ImportAdded>(), isA<ImportAdded>()]);
    final added = [for (final o in outcomes) (o as ImportAdded).book.id];
    expect(added.toSet(), hasLength(2));
    expect(store.books.map((b) => b.id).toSet(), added.toSet());
    expect(store.importDone, 2);
    expect(store.isImporting, isFalse);
    expect(counter.fullBookSelects, isEmpty);
  });
}
