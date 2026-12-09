import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// PlatformFile has no public constructor in file_picker 13, so the test
/// supplies the file-backed subset that the import reads.
base class _PickedFile extends PlatformFile {
  _PickedFile(this._file);

  final File _file;

  @override
  String get name => p.basename(_file.path);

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

Future<ImportResult> _prepareSync(File f, {required Directory outDir}) async =>
    prepareImportSync(f, outDir: outDir);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory booksDir;
  late Directory convertedDir;
  late File source;
  late List<int> sourceBytes;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('import_copy_test');
    booksDir = Directory(p.join(tempDir.path, 'support', 'books'));
    convertedDir = Directory(p.join(tempDir.path, 'support', 'converted'));
    final fixture = File(p.join('test', 'fixtures', 'epub', 'alice.epub'));
    sourceBytes = await fixture.readAsBytes();
    source = File(p.join(tempDir.path, 'picked.epub'));
    await source.writeAsBytes(sourceBytes);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  PlatformFile pickedFile() => _PickedFile(source);

  ImportService service(Future<DbResult<void>> Function(Book book) addBook) =>
      ImportService(
        booksDir: booksDir,
        convertedDir: convertedDir,
        prepare: _prepareSync,
        addBook: addBook,
        findBookIdByContentHash: (_) async => const DbOk(null),
        getBook: (_) async => const DbFailure(DbFailureReason.notFound),
      );

  test('a picked file\'s copy lands in the books dir', () async {
    Book? captured;

    final outcomes = await service((book) async {
      captured = book;
      return const DbOk(null);
    }).importPicked([pickedFile()]);

    final added = outcomes.single as ImportAdded;
    expect(captured, isNotNull);
    expect(captured!.id, added.book.id);
    expect(captured!.filePath, isNot(source.path));
    expect(p.isWithin(booksDir.path, captured!.filePath), isTrue);
    expect(p.basename(captured!.filePath), '${captured!.id}.epub');
    expect(await File(captured!.filePath).readAsBytes(), sourceBytes);
  });

  test('a book that is not added leaves no file', () async {
    final outcomes = await service(
      (book) async => const DbFailure(DbFailureReason.duplicate),
    ).importPicked([pickedFile()]);

    expect(outcomes.single, isNot(isA<ImportAdded>()));
    expect(booksDir.listSync(), isEmpty);
  });
}
