import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/database/content_hash.dart';
import 'package:arcana_ebook_reader/database/database.dart' as db;
import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/pdf/pdf_import_check.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../formats/helpers.dart';
import 'pdf_fixtures.dart';

Future<ImportResult> _prepareSync(File f, {required Directory outDir}) async =>
    prepareImportSync(f, outDir: outDir);

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.AppDatabase database;
  late Directory root;
  late Directory pickedDir;
  late Directory booksDir;
  late Directory convertedDir;

  setUp(() async {
    database = db.AppDatabase.forTesting(NativeDatabase.memory());
    await DatabaseService.initialize(database);
    root = await Directory.systemTemp.createTemp('import_service_pdf_test');
    pickedDir = await Directory(p.join(root.path, 'picked')).create();
    booksDir = Directory(p.join(root.path, 'books'));
    convertedDir = Directory(p.join(root.path, 'converted'));
  });

  tearDown(() async {
    await database.close();
    await root.delete(recursive: true);
  });

  ImportService service({
    PrepareImport? prepare,
    CheckPdf? checkPdf,
    Future<String?> Function(String path)? hashFile,
    Future<DbResult<String?>> Function(String hash)? findBookIdByContentHash,
    Future<DbResult<void>> Function(Book book)? addBook,
  }) => ImportService(
    booksDir: booksDir,
    convertedDir: convertedDir,
    prepare: prepare ?? _prepareSync,
    checkPdf: checkPdf ?? checkPdfImport,
    hashFile: hashFile ?? contentHashOfFile,
    findBookIdByContentHash:
        findBookIdByContentHash ?? DatabaseService.findBookIdByContentHash,
    addBook: addBook ?? DatabaseService.addBook,
  );

  Future<File> pickedPdf(String name, Uint8List bytes) =>
      writePdf(pickedDir, name, bytes);

  int count(Directory dir) => dir.existsSync() ? dir.listSync().length : 0;

  Future<List<Book>> rows() async {
    final result = await DatabaseService.getAllBooks();
    return (result as DbOk<List<Book>>).value;
  }

  Future<void> expectNothingAdded() async {
    expect(await rows(), isEmpty);
    expect(count(booksDir), 0);
  }

  group('a fake check decides a PDF', () {
    test('a PDF that needs a password is refused as protected', () async {
      final file = await pickedPdf('locked.pdf', plainPdf());
      final outcome = await service(
        checkPdf: (_) async => throw const ImportException(
          ImportErrorKind.drmProtected,
          'needs a password',
          detected: 'pdf',
        ),
      ).importFile(file.path, fileName: 'locked.pdf');

      expect(
        outcome,
        isA<ImportFailed>()
            .having((o) => o.problem, 'problem', ImportProblem.protected)
            .having((o) => o.headline, 'headline', 'locked.pdf is protected'),
      );
      await expectNothingAdded();
    });

    test('a PDF the check calls corrupt is unreadable', () async {
      final file = await pickedPdf('bad.pdf', plainPdf());
      final outcome = await service(
        checkPdf: (_) async => throw const ImportException(
          ImportErrorKind.corrupt,
          'no pages',
          detected: 'pdf',
        ),
      ).importFile(file.path, fileName: 'bad.pdf');

      expect(
        outcome,
        isA<ImportFailed>().having(
          (o) => o.problem,
          'problem',
          ImportProblem.unreadable,
        ),
      );
      await expectNothingAdded();
    });

    test("the check's cover reaches the stored book", () async {
      final file = await pickedPdf('book.pdf', plainPdf());
      final cover = Uint8List.fromList([1, 2, 3, 4, 5]);
      final outcome = await service(
        checkPdf: (_) async => PdfImportCheck(
          pageCount: 7,
          cover: cover,
          coverMediaType: 'image/png',
        ),
      ).importFile(file.path, fileName: 'book.pdf');

      expect(outcome, isA<ImportAdded>());
      final stored = (await rows()).single;
      expect(stored.fileType, 'pdf');
      expect(stored.coverImageData, cover);
      // The library's own page count (1 page here) wins over the check's.
      expect(stored.totalPages, 1);
    });

    test('the check runs once, after prepare, on the picked file', () async {
      final file = await pickedPdf('order.pdf', plainPdf());
      final calls = <String>[];
      final checked = <String>[];
      final outcome = await service(
        hashFile: (path) async {
          calls.add('hash');
          return contentHashOfFile(path);
        },
        findBookIdByContentHash: (hash) async {
          calls.add('lookup');
          return DbOk<String?>(null);
        },
        prepare: (f, {required outDir}) {
          calls.add('prepare');
          return _prepareSync(f, outDir: outDir);
        },
        checkPdf: (f) async {
          calls.add('check');
          checked.add(f.path);
          return const PdfImportCheck(pageCount: 1);
        },
        addBook: (book) {
          calls.add('add');
          return DatabaseService.addBook(book);
        },
      ).importFile(file.path, fileName: 'order.pdf');

      expect(outcome, isA<ImportAdded>());
      expect(calls, ['hash', 'lookup', 'prepare', 'check', 'add']);
      expect(checked, [file.path]);
    });

    test('a duplicate PDF is never checked', () async {
      final file = await pickedPdf('dup.pdf', plainPdf());
      var prepared = false;
      var checked = false;
      final outcome = await service(
        findBookIdByContentHash: (hash) async => DbOk<String?>('existing-id'),
        prepare: (f, {required outDir}) {
          prepared = true;
          return _prepareSync(f, outDir: outDir);
        },
        checkPdf: (_) async {
          checked = true;
          return const PdfImportCheck(pageCount: 1);
        },
      ).importFile(file.path, fileName: 'dup.pdf');

      expect(
        outcome,
        isA<ImportDuplicate>().having(
          (o) => o.existingBookId,
          'existingBookId',
          'existing-id',
        ),
      );
      expect(prepared, isFalse);
      expect(checked, isFalse);
    });

    test('a book that is not a PDF is never checked', () async {
      final file = File(p.join(pickedDir.path, 'alice.epub'))
        ..writeAsBytesSync(fixtureBytes('epub/alice.epub'));
      var checks = 0;
      final outcome = await service(
        checkPdf: (_) async {
          checks++;
          return const PdfImportCheck(pageCount: 1);
        },
      ).importFile(file.path, fileName: 'alice.epub');

      expect(outcome, isA<ImportAdded>());
      expect(checks, 0);
      expect((await rows()).single.fileType, 'epub');
    });
  });

  group('the real check, end to end', () {
    test(
      'a PDF that needs a user password is refused and nothing is added',
      () async {
        final file = await pickedPdf('secret.pdf', userPasswordPdf());
        final outcome = await service().importFile(
          file.path,
          fileName: 'secret.pdf',
        );

        expect(
          outcome,
          isA<ImportFailed>()
              .having((o) => o.problem, 'problem', ImportProblem.protected)
              .having((o) => o.headline, 'headline', 'secret.pdf is protected'),
        );
        await expectNothingAdded();
      },
    );

    test('a PDF with an owner password only is added', () async {
      final file = await pickedPdf('owner.pdf', ownerPasswordOnlyPdf());
      final outcome = await service().importFile(
        file.path,
        fileName: 'owner.pdf',
      );

      expect(outcome, isA<ImportAdded>());
      expect((await rows()).single.fileType, 'pdf');
      expect(count(booksDir), 1);
    });

    test('a plain PDF is added with page 1 as its cover', () async {
      final file = await pickedPdf('plain.pdf', plainPdf(pages: 3));
      final outcome = await service().importFile(
        file.path,
        fileName: 'plain.pdf',
      );

      expect(outcome, isA<ImportAdded>());
      final stored = (await rows()).single;
      expect(stored.fileType, 'pdf');
      expect(stored.totalPages, 3);
      expect(stored.coverImageData.take(8).toList(), _pngSignature);
    });
  });
}
