import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/database/db_result.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/widgets/importBooks.dart';
import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<int> _minimalEpub() {
  final archive = Archive()
    ..addFile(
      ArchiveFile.string(
        'META-INF/container.xml',
        '<container><rootfiles>'
            '<rootfile full-path="content.opf"/>'
            '</rootfiles></container>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'content.opf',
        '<package><metadata>'
            '<dc:title>Test Title</dc:title>'
            '<dc:creator>Test Author</dc:creator>'
            '</metadata></package>',
      ),
    );
  return ZipEncoder().encode(archive);
}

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory booksDir;
  late File source;
  late List<int> sourceBytes;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('import_copy_test');
    booksDir = Directory(p.join(tempDir.path, 'support', 'books'));
    sourceBytes = _minimalEpub();
    source = File(p.join(tempDir.path, 'picked.epub'));
    await source.writeAsBytes(sourceBytes);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  PlatformFile pickedFile() => _PickedFile(source);

  test('copyIntoLibrary creates the books dir and copies the bytes', () async {
    expect(booksDir.existsSync(), isFalse);

    final copy = await copyIntoLibrary(
      source.path,
      'book-1',
      'epub',
      booksDir: booksDir,
    );

    expect(booksDir.existsSync(), isTrue);
    expect(copy.path, p.join(booksDir.path, 'book-1.epub'));
    expect(await copy.readAsBytes(), sourceBytes);
  });

  test('importBookFile stores a path inside the books dir', () async {
    Book? captured;

    final id = await importBookFile(
      pickedFile(),
      booksDir: booksDir,
      addBook: (book) async {
        captured = book;
        return const DbOk(null);
      },
    );

    expect(id, isNotNull);
    expect(captured, isNotNull);
    expect(captured!.id, id);
    expect(captured!.filePath, isNot(source.path));
    expect(p.isWithin(booksDir.path, captured!.filePath), isTrue);
    expect(p.basename(captured!.filePath), '$id.epub');
    expect(await File(captured!.filePath).readAsBytes(), sourceBytes);
  });

  test('importBookFile leaves no file when the book is not added', () async {
    final id = await importBookFile(
      pickedFile(),
      booksDir: booksDir,
      addBook: (book) async => const DbFailure(DbFailureReason.duplicate),
    );

    expect(id, isNull);
    expect(booksDir.listSync(), isEmpty);
  });
}
