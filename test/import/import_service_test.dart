import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/database/content_hash.dart';
import 'package:arcana_ebook_reader/database/database.dart' as db;
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../formats/helpers.dart';

/// PlatformFile has no public constructor in file_picker 13, so the test
/// supplies the file-backed subset that the import reads.
base class _PickedFile extends PlatformFile {
  _PickedFile(this._file, {this.uriOverride});

  final File _file;
  final Uri? uriOverride;

  @override
  String get name => p.basename(_file.path);

  @override
  Uri get uri => uriOverride ?? _file.uri;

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

Future<ImportResult> _prepareSync(File f, {required Directory outDir}) async =>
    prepareImportSync(f, outDir: outDir);

/// Wraps a [PrepareImport] and counts its calls.
class _CountingPrepare {
  _CountingPrepare([PrepareImport? inner]) : _inner = inner ?? _prepareSync;

  final PrepareImport _inner;
  int calls = 0;

  Future<ImportResult> call(File f, {required Directory outDir}) {
    calls++;
    return _inner(f, outDir: outDir);
  }
}

Matcher _failed(ImportProblem problem) =>
    isA<ImportFailed>().having((o) => o.problem, 'problem', problem);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.AppDatabase database;
  late Directory root;
  late Directory pickedDir;
  late Directory booksDir;
  late Directory convertedDir;
  late File blocker;

  setUp(() async {
    database = db.AppDatabase.forTesting(NativeDatabase.memory());
    await DatabaseService.initialize(database);
    root = await Directory.systemTemp.createTemp('import_service_test');
    pickedDir = await Directory(p.join(root.path, 'picked')).create();
    booksDir = Directory(p.join(root.path, 'books'));
    convertedDir = Directory(p.join(root.path, 'converted'));
    blocker = File(p.join(root.path, 'blocker'))..writeAsStringSync('a file');
  });

  tearDown(() async {
    await database.close();
    await root.delete(recursive: true);
  });

  ImportService service({
    Future<String?> Function(String path)? hashFile,
    PrepareImport prepare = _prepareSync,
    Future<DbResult<void>> Function(Book book)? addBook,
    Future<DbResult<String?>> Function(String hash)? findBookIdByContentHash,
    Future<DbResult<Book>> Function(String id)? getBook,
    Directory? books,
    Directory? converted,
  }) => ImportService(
    booksDir: books ?? booksDir,
    convertedDir: converted ?? convertedDir,
    hashFile: hashFile ?? contentHashOfFile,
    prepare: prepare,
    addBook: addBook ?? DatabaseService.addBook,
    findBookIdByContentHash:
        findBookIdByContentHash ?? DatabaseService.findBookIdByContentHash,
    getBook: getBook ?? DatabaseService.getBook,
  );

  File picked(String name, List<int> bytes) {
    final file = File(p.join(pickedDir.path, name));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    return file;
  }

  String fixturePath(String rel) => fixture(rel).absolute.path;

  int count(Directory dir) => dir.existsSync() ? dir.listSync().length : 0;

  Future<List<Book>> rows() async {
    final result = await DatabaseService.getAllBooks();
    return (result as DbOk<List<Book>>).value;
  }

  Future<ImportOutcome> importBytes(
    String name,
    List<int> bytes, {
    ImportService? using,
  }) {
    final file = picked(name, bytes);
    return (using ?? service()).importFile(file.path, fileName: name);
  }

  void expectNothingImported() {
    expect(count(booksDir), 0);
    expect(count(convertedDir), 0);
  }

  group('AC 1: unreadable files add nothing', () {
    final cases = <String, List<int>>{
      'a corrupt zip': [
        0x50,
        0x4B,
        3,
        4,
        ...List.generate(300, (i) => (i * 37) % 251),
      ],
      'a 0-byte file': const <int>[],
      'a truncated EPUB': fixtureBytes('epub/alice.epub').sublist(0, 2000),
      'a JPEG renamed photo.pdf': [
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        ...List.filled(64, 1),
      ],
      'a PNG image': [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        ...List.filled(64, 0),
      ],
    };
    for (final MapEntry(key: name, value: bytes) in cases.entries) {
      test(name, () async {
        final fileName = name.contains('photo') ? 'photo.pdf' : 'book.epub';

        final outcome = await importBytes(fileName, bytes);

        expect(outcome, _failed(ImportProblem.unreadable));
        expect((outcome as ImportFailed).reason, isNotEmpty);
        expect(outcome.headline, "$fileName couldn't be read");
        expect(await rows(), isEmpty);
        expectNothingImported();
      });
    }

    test('a PNG image is refused as unknownFormat', () async {
      Future<ImportResult> spy(File f, {required Directory outDir}) async {
        try {
          return prepareImportSync(f, outDir: outDir);
        } on ImportException catch (e) {
          expect(e.kind, ImportErrorKind.unknownFormat);
          rethrow;
        }
      }

      final outcome = await importBytes(
        'a.png',
        cases['a PNG image']!,
        using: service(prepare: spy),
      );

      expect(outcome, _failed(ImportProblem.unreadable));
    });
  });

  group('AC 2: unsupported and protected files add nothing', () {
    final cases = <String, List<int>>{
      'CBR': [...ascii.encode('Rar!'), 0x1A, 7, 0, ...List.filled(32, 0)],
      'DjVu': [...ascii.encode('AT&TFORM'), ...List.filled(32, 0)],
      'HTML': utf8.encode(
        '<!DOCTYPE html>\n<html><head><title>x</title></head><body><p>x</p></body></html>',
      ),
      'RTF': utf8.encode(r'{\rtf1\ansi\deff0 {\fonttbl {\f0 Times;}} Hello}'),
      'ODT': zipBytes(
        {
          'mimetype': 'application/vnd.oasis.opendocument.text'.codeUnits,
          'content.xml': '<x/>'.codeUnits,
        },
        stored: {'mimetype'},
      ),
      'DOCX': zipBytes({
        '[Content_Types].xml': '<Types/>'.codeUnits,
        'word/document.xml': '<w/>'.codeUnits,
      }),
      'Big5 text': fixtureBytes('txt/xiyouji-big5.txt'),
    };
    for (final MapEntry(key: name, value: bytes) in cases.entries) {
      test(name, () async {
        final outcome = await importBytes('book.txt', bytes);

        expect(outcome, _failed(ImportProblem.unsupported));
        expect(
          (outcome as ImportFailed).headline,
          "book.txt: this format isn't supported yet",
        );
        expect(outcome.reason, isNotEmpty);
        expect(await rows(), isEmpty);
        expectNothingImported();
      });
    }

    test('an EPUB with Adobe rights is protected', () async {
      final outcome = await importBytes(
        'locked.epub',
        miniEpub(extra: {'META-INF/rights.xml': '<rights/>'}),
      );

      expect(outcome, _failed(ImportProblem.protected));
      expect((outcome as ImportFailed).headline, 'locked.epub is protected');
      expect(await rows(), isEmpty);
      expectNothingImported();
    });

    test('a cut format reaches the same message', () async {
      final outcome = await importBytes(
        'cut.mobi',
        fixtureBytes('mobi7/alice.mobi'),
        using: service(
          prepare: (f, {required outDir}) async => throw const ImportException(
            ImportErrorKind.unsupportedFormat,
            'cut',
          ),
        ),
      );

      expect(outcome, _failed(ImportProblem.unsupported));
      expect((outcome as ImportFailed).reason, 'cut');
      expect(await rows(), isEmpty);
      expectNothingImported();
    });
  });

  group('every kind maps to its row', () {
    const expected = {
      ImportErrorKind.empty: ImportProblem.unreadable,
      ImportErrorKind.truncated: ImportProblem.unreadable,
      ImportErrorKind.corrupt: ImportProblem.unreadable,
      ImportErrorKind.unknownFormat: ImportProblem.unreadable,
      ImportErrorKind.tooLarge: ImportProblem.unreadable,
      ImportErrorKind.unsupportedFormat: ImportProblem.unsupported,
      ImportErrorKind.unsupportedCompression: ImportProblem.unsupported,
      ImportErrorKind.drmProtected: ImportProblem.protected,
      ImportErrorKind.io: ImportProblem.notSaved,
    };
    test('the table covers every kind', () {
      expect(expected.keys, unorderedEquals(ImportErrorKind.values));
    });
    for (final MapEntry(key: kind, value: problem) in expected.entries) {
      test(
        '${kind.name} gives ${problem.name} and the library\'s message',
        () async {
          final outcome = await importBytes(
            'x.epub',
            [1, 2, 3],
            using: service(
              prepare: (f, {required outDir}) async =>
                  throw ImportException(kind, 'message for ${kind.name}'),
            ),
          );

          expect(outcome, _failed(problem));
          expect((outcome as ImportFailed).reason, 'message for ${kind.name}');
        },
      );
    }

    test('an error that is not an ImportException is unexpected', () async {
      final outcome = await importBytes(
        'x.epub',
        [1, 2, 3],
        using: service(
          prepare: (f, {required outDir}) async => throw StateError('boom'),
        ),
      );

      expect(outcome, _failed(ImportProblem.unexpected));
      expect((outcome as ImportFailed).headline, "x.epub couldn't be imported");
      expect(outcome.reason, contains('boom'));
    });
  });

  test('AC 3: the same content under two names is a duplicate', () async {
    final bytes = fixtureBytes('epub/alice.epub');

    final first = await importBytes('first.epub', bytes);
    final second = await importBytes('second.epub', bytes);

    expect(first, isA<ImportAdded>());
    expect(
      second,
      isA<ImportDuplicate>().having(
        (o) => o.existingBookId,
        'existingBookId',
        (first as ImportAdded).book.id,
      ),
    );
    expect(await rows(), hasLength(1));
    expect(count(booksDir), 1);
  });

  group('DECISION-27: a duplicate is recognised before any conversion', () {
    test('the same TXT under two names: the second runs no prepare and '
        'rewrites nothing', () async {
      final path = fixturePath('txt/pride-utf8.txt');
      final prepare = _CountingPrepare(prepareImport);
      final svc = service(prepare: prepare.call);

      final first = await svc.importFile(path, fileName: 'pride.txt');

      expect(first, isA<ImportAdded>());
      expect(prepare.calls, 1);
      final converted = convertedDir.listSync().whereType<File>().single;
      final bytes = converted.readAsBytesSync();
      converted.setLastModifiedSync(DateTime.utc(2020, 1, 2, 3, 4, 5));
      final mtime = converted.lastModifiedSync();

      final second = await svc.importFile(path, fileName: 'Pride Copy.txt');

      expect(
        second,
        isA<ImportDuplicate>().having(
          (o) => o.existingBookId,
          'existingBookId',
          (first as ImportAdded).book.id,
        ),
      );
      expect(prepare.calls, 1, reason: 'the second import ran no prepare');
      final after = convertedDir.listSync().whereType<File>().single;
      expect(after.path, converted.path);
      expect(after.readAsBytesSync(), bytes);
      expect(after.lastModifiedSync(), mtime);
      expect(mtime.year, 2020, reason: 'the past mtime was set');
      expect(count(booksDir), 1);
      expect(await rows(), hasLength(1));
    });

    test('a hit on a real row returns its id and runs no prepare', () async {
      final path = fixturePath('txt/pride-utf8.txt');
      final added = await DatabaseService.addBook(
        Book(
          id: 'row',
          title: 'Row',
          author: 'Author',
          addedDate: DateTime(2026, 12, 5),
          isFavorite: 0,
          filePath: path,
          fileType: 'txt',
          fileSize: 1,
          lastReadLocator: '',
          coverImageData: const <int>[],
          contentHash: await contentHashOfFile(path),
        ),
      );
      expect(added, isA<DbOk<void>>());
      final prepare = _CountingPrepare();

      final outcome = await service(prepare: prepare.call)
          .importFile(path, fileName: 'anything.txt');

      expect(
        outcome,
        isA<ImportDuplicate>().having((o) => o.existingBookId, 'id', 'row'),
      );
      expect(prepare.calls, 0);
      expectNothingImported();
      expect(await rows(), hasLength(1));
    });

    test('a null hash skips the lookup and goes on to prepare', () async {
      var lookups = 0;
      final prepare = _CountingPrepare();

      final outcome = await service(
        hashFile: (path) async => null,
        prepare: prepare.call,
        findBookIdByContentHash: (hash) async {
          lookups++;
          return const DbOk(null);
        },
      ).importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

      expect(outcome, isA<ImportAdded>());
      expect(lookups, 0);
      expect(prepare.calls, 1);
    });

    test('a null hash on a file prepare rejects gives the kind row', () async {
      var lookups = 0;
      final prepare = _CountingPrepare(
        (f, {required outDir}) async =>
            throw const ImportException(ImportErrorKind.corrupt, 'damaged'),
      );

      final outcome = await service(
        hashFile: (path) async => null,
        prepare: prepare.call,
        findBookIdByContentHash: (hash) async {
          lookups++;
          return const DbOk(null);
        },
      ).importFile(p.join(pickedDir.path, 'gone.epub'), fileName: 'gone.epub');

      expect(outcome, _failed(ImportProblem.unreadable));
      expect((outcome as ImportFailed).reason, 'damaged');
      expect(lookups, 0);
      expect(prepare.calls, 1);
      expectNothingImported();
    });

    test(
      'a file that cannot be read reaches the error row of prepare',
      () async {
        var lookups = 0;
        final prepare = _CountingPrepare(prepareImport);

        final outcome =
            await service(
              prepare: prepare.call,
              findBookIdByContentHash: (hash) async {
                lookups++;
                return const DbOk(null);
              },
            ).importFile(
              p.join(pickedDir.path, 'missing.epub'),
              fileName: 'm.epub',
            );

        expect(outcome, isA<ImportFailed>());
        expect(lookups, 0);
        expect(prepare.calls, 1);
        expectNothingImported();
      },
    );
  });

  group('AC 4: a failed write leaves nothing behind', () {
    test('a copy that fails removes the converted output too', () async {
      final badBooks = Directory(p.join(blocker.path, 'books'));

      final outcome = await service(books: badBooks)
          .importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

      expect(outcome, _failed(ImportProblem.notSaved));
      expect((outcome as ImportFailed).headline, "pride.txt couldn't be saved");
      expect(outcome.reason, isNotEmpty);
      expect(await rows(), isEmpty);
      expect(count(convertedDir), 0);
    });

    test('a converted dir that cannot be written is notSaved', () async {
      final badConverted = Directory(p.join(blocker.path, 'converted'));

      final outcome = await service(converted: badConverted)
          .importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

      expect(outcome, _failed(ImportProblem.notSaved));
      expect(await rows(), isEmpty);
      expect(count(booksDir), 0);
    });

    test('the same TXT twice keeps the one converted file', () async {
      final path = fixturePath('txt/pride-utf8.txt');
      final first = await service().importFile(path, fileName: 'pride.txt');

      final second = await service().importFile(path, fileName: 'pride.txt');

      expect(first, isA<ImportAdded>());
      expect(second, isA<ImportDuplicate>());
      expect(count(convertedDir), 1);
      expect(count(booksDir), 1);
      expect(await rows(), hasLength(1));
    });

    test('a duplicate of a book converted by another version runs no prepare '
        'and writes no output', () async {
      final path = fixturePath('txt/pride-utf8.txt');
      final hash = await contentHashOfFile(path);
      final existing = picked(
        'existing.txt',
        fixture('txt/pride-utf8.txt').readAsBytesSync(),
      );
      await DatabaseService.addBook(
        Book(
          id: 'old',
          title: 'Old',
          author: 'Author',
          addedDate: DateTime(2026, 12, 5),
          isFavorite: 0,
          filePath: existing.path,
          fileType: 'txt',
          fileSize: 1,
          lastReadLocator: '',
          coverImageData: const <int>[],
          contentHash: hash,
          converterVersion: 0,
        ),
      );
      expect(count(convertedDir), 0);
      final prepare = _CountingPrepare();

      final outcome = await service(prepare: prepare.call)
          .importFile(path, fileName: 'pride.txt');

      expect(
        outcome,
        isA<ImportDuplicate>().having((o) => o.existingBookId, 'id', 'old'),
      );
      expect(prepare.calls, 0);
      expect(count(convertedDir), 0);
      expect(count(booksDir), 0);
      expect(await rows(), hasLength(1));
    });

    test('a failed add leaves no copy and no converted output', () async {
      final outcome = await service(
        addBook: (book) async =>
            const DbFailure(DbFailureReason.unavailable, 'disk full'),
      ).importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

      expect(outcome, _failed(ImportProblem.notSaved));
      expect((outcome as ImportFailed).reason, 'disk full');
      expect(count(booksDir), 0);
      expect(count(convertedDir), 0);
    });

    test('a failed add that is not unavailable is unexpected', () async {
      final outcome = await service(
        addBook: (book) async => const DbFailure(DbFailureReason.constraint),
      ).importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

      expect(outcome, _failed(ImportProblem.unexpected));
      expect(count(booksDir), 0);
      expect(count(convertedDir), 0);
    });

    test('an add that throws leaves nothing behind', () async {
      final outcome = await service(
        addBook: (book) async => throw StateError('closed'),
      ).importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

      expect(outcome, _failed(ImportProblem.notSaved));
      expect(count(booksDir), 0);
      expect(count(convertedDir), 0);
    });

    test(
      'a failed lookup runs no prepare and writes and copies nothing',
      () async {
        final prepare = _CountingPrepare();

        final outcome = await service(
          prepare: prepare.call,
          findBookIdByContentHash: (hash) async =>
              const DbFailure(DbFailureReason.unavailable, 'locked'),
        ).importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

        expect(outcome, _failed(ImportProblem.notSaved));
        expect((outcome as ImportFailed).reason, 'locked');
        expect(prepare.calls, 0);
        expect(count(booksDir), 0);
        expect(count(convertedDir), 0);
        expect(await rows(), isEmpty);
      },
    );

    test('a failed lookup that is not unavailable is unexpected', () async {
      final outcome = await service(
        findBookIdByContentHash: (hash) async =>
            const DbFailure(DbFailureReason.unknown),
      ).importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

      expect(outcome, _failed(ImportProblem.unexpected));
    });

    test('a duplicate found at the insert deletes the copy', () async {
      var lookups = 0;
      final outcome = await service(
        findBookIdByContentHash: (hash) async =>
            DbOk(lookups++ == 0 ? null : 'winner'),
        addBook: (book) async => const DbFailure(DbFailureReason.duplicate),
        getBook: (id) async => const DbFailure(DbFailureReason.unavailable),
      ).importFile(fixturePath('txt/pride-utf8.txt'), fileName: 'pride.txt');

      expect(
        outcome,
        isA<ImportDuplicate>().having((o) => o.existingBookId, 'id', 'winner'),
      );
      expect(count(booksDir), 0);
      expect(count(convertedDir), 1, reason: 'the row that won may use it');
    });

    test('a duplicate at the insert whose re-lookup fails has no id', () async {
      var lookups = 0;
      final outcome = await service(
        findBookIdByContentHash: (hash) async => lookups++ == 0
            ? const DbOk(null)
            : const DbFailure(DbFailureReason.unavailable),
        addBook: (book) async => const DbFailure(DbFailureReason.duplicate),
      ).importFile(fixturePath('epub/alice.epub'), fileName: 'alice.epub');

      expect(
        outcome,
        isA<ImportDuplicate>().having((o) => o.existingBookId, 'id', isNull),
      );
      expect(count(booksDir), 0);
    });
  });

  test(
    'AC 6: the title is decoded and a missing author is "Unknown author"',
    () async {
      final bytes = zipBytes(
        {
          'mimetype': 'application/epub+zip'.codeUnits,
          'META-INF/container.xml':
              '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                      '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'
                  .codeUnits,
          'OEBPS/content.opf':
              '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
                      '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">x</dc:identifier>'
                      '<dc:title>Pride &amp; Prejudice</dc:title><dc:language>en</dc:language></metadata>'
                      '<manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest>'
                      '<spine><itemref idref="c"/></spine></package>'
                  .codeUnits,
          'OEBPS/c.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c</title></head><body><p>Hi</p></body></html>'
              .codeUnits,
        },
        stored: {'mimetype'},
      );

      final outcome = await importBytes('pride.epub', bytes);

      final book = (outcome as ImportAdded).book;
      expect(book.title, 'Pride & Prejudice');
      expect(book.author, 'Unknown author');
      expect(book.language, 'en');
      expect(book.contentHash, isNotNull);
      expect(book.converterVersion, isNull);
      final stored = (await rows()).single;
      expect(stored.title, 'Pride & Prejudice');
      expect(stored.author, 'Unknown author');
    },
  );

  test('a book with an author stores it', () async {
    final outcome = await importBytes(
      'alice.epub',
      fixtureBytes('epub/alice.epub'),
    );

    final book = (outcome as ImportAdded).book;
    expect(book.author, isNot('Unknown author'));
    expect(book.author, isNotEmpty);
    expect(book.fileType, 'epub');
    expect(book.fileSize, fixtureBytes('epub/alice.epub').length);
    expect(p.isWithin(booksDir.path, book.filePath), isTrue);
    expect(p.basename(book.filePath), endsWith('.epub'));
  });

  group('AC 7: a cancelled picker', () {
    test('an empty pick returns nothing and writes nothing', () async {
      final outcomes = await service().importPicked(const []);

      expect(outcomes, isEmpty);
      expect(booksDir.existsSync(), isFalse);
      expect(convertedDir.existsSync(), isFalse);
      expect(await rows(), isEmpty);
    });
  });

  group('importPicked', () {
    test('a picked file with no path is unreadable', () async {
      final file = picked('remote.epub', fixtureBytes('epub/alice.epub'));
      final remote = _PickedFile(
        file,
        uriOverride: Uri.parse('https://example.com/remote.epub'),
      );

      final outcomes = await service().importPicked([remote]);

      expect(outcomes, hasLength(1));
      expect(outcomes.single, _failed(ImportProblem.unreadable));
      expect(outcomes.single.fileName, 'remote.epub');
      expect(count(booksDir), 0);
    });

    test('files are imported one at a time, in order', () async {
      var running = 0;
      var peak = 0;
      final order = <String>[];
      Future<ImportResult> slow(File f, {required Directory outDir}) async {
        running++;
        if (running > peak) peak = running;
        order.add(p.basename(f.path));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final r = prepareImportSync(f, outDir: outDir);
        running--;
        return r;
      }

      final files = [
        _PickedFile(picked('a.epub', fixtureBytes('epub/alice.epub'))),
        _PickedFile(picked('b.txt', fixtureBytes('txt/pride-utf8.txt'))),
        _PickedFile(picked('c.pdf', fixtureBytes('pdf/classic.pdf'))),
      ];

      final outcomes = await service(prepare: slow).importPicked(files);

      expect(peak, 1);
      expect(order, ['a.epub', 'b.txt', 'c.pdf']);
      expect(outcomes, everyElement(isA<ImportAdded>()));
      expect(await rows(), hasLength(3));
    });

    test('one bad file does not stop the rest', () async {
      final files = [
        _PickedFile(picked('bad.epub', const <int>[])),
        _PickedFile(picked('good.epub', fixtureBytes('epub/alice.epub'))),
      ];

      final outcomes = await service().importPicked(files);

      expect(outcomes[0], _failed(ImportProblem.unreadable));
      expect(outcomes[1], isA<ImportAdded>());
      expect(await rows(), hasLength(1));
    });
  });

  group('AC 9: the extension never decides', () {
    final cases = <String, (String, String, String)>{
      'upper-case EPUB': ('ALICE.EPUB', 'epub/alice.epub', 'epub'),
      'no extension': ('alice', 'epub/alice.epub', 'epub'),
      'upper-case PDF': ('SAMPLE.PDF', 'pdf/classic.pdf', 'pdf'),
      'mixed-case Txt': ('Moby.Txt', 'txt/pride-utf8.txt', 'txt'),
    };
    for (final MapEntry(key: label, value: (name, rel, type))
        in cases.entries) {
      test('$label imports as $type', () async {
        final file = picked(name, fixtureBytes(rel));

        final outcomes = await service().importPicked([_PickedFile(file)]);

        expect(outcomes.single, isA<ImportAdded>());
        final stored = await rows();
        expect(stored, hasLength(1));
        expect(stored.single.fileType, type);
        final copies = booksDir.listSync();
        expect(copies, hasLength(1));
        expect(
          p.extension(copies.single.path),
          p.extension(name).toLowerCase(),
        );
        expect(stored.single.filePath, copies.single.path);
      });
    }
  });

  group('AC 10: deleting a converted book removes its converted EPUB', () {
    test('import then delete returns the converted dir to its start', () async {
      final before = count(convertedDir);
      final outcome = await service().importFile(
        fixturePath('txt/pride-utf8.txt'),
        fileName: 'pride.txt',
      );
      final book = (outcome as ImportAdded).book;
      expect(count(convertedDir), before + 1);
      expect(book.converterVersion, converterVersion);

      final result = await DatabaseService.removeBook(
        book.id,
        convertedDir: convertedDir,
      );

      expect(result, isA<DbOk<void>>());
      expect(count(convertedDir), before);
      expect(File(book.filePath).existsSync(), isFalse);
    });

    test('a converted file already gone does not fail the delete', () async {
      final outcome = await service().importFile(
        fixturePath('txt/pride-utf8.txt'),
        fileName: 'pride.txt',
      );
      final book = (outcome as ImportAdded).book;
      File(
        convertedPathFor(
          book.contentHash!,
          book.converterVersion!,
          booksDir: convertedDir.path,
        ),
      ).deleteSync();

      final result = await DatabaseService.removeBook(
        book.id,
        convertedDir: convertedDir,
      );

      expect(result, isA<DbOk<void>>());
      expect(count(convertedDir), 0);
    });
  });

  group('DECISION-22: one hash for the same bytes', () {
    for (final rel in [
      'epub/alice.epub',
      'txt/pride-utf8.txt',
      'pdf/classic.pdf',
    ]) {
      test(
        'contentHashOfFile equals prepareImport\'s sha256 for $rel',
        () async {
          final f = fixture(rel).absolute;
          final out = Directory(p.join(root.path, 'pin'));

          final r = await prepareImport(f, outDir: out);

          expect(await contentHashOfFile(f.path), r.sha256);
        },
      );
    }

    test(
      'a fallback-hashed row is found when the same file is imported',
      () async {
        final existing = picked(
          'existing.epub',
          fixtureBytes('epub/alice.epub'),
        );
        final added = await DatabaseService.addBook(
          Book(
            id: 'legacy',
            title: 'Alice',
            author: 'Carroll',
            addedDate: DateTime(2026, 12, 5),
            isFavorite: 0,
            filePath: existing.path,
            fileType: 'epub',
            fileSize: existing.lengthSync(),
            lastReadLocator: '',
            coverImageData: const <int>[],
          ),
        );
        expect(added, isA<DbOk<void>>());
        expect((await rows()).single.contentHash, isNotNull);

        final outcome = await service().importFile(
          fixturePath('epub/alice.epub'),
          fileName: 'alice.epub',
        );

        expect(
          outcome,
          isA<ImportDuplicate>().having(
            (o) => o.existingBookId,
            'id',
            'legacy',
          ),
        );
        expect(await rows(), hasLength(1));
        expect(count(booksDir), 0);
      },
    );
  });
}
