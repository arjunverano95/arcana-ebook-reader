import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/cbz_pages.dart';
import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// A fresh empty folder under the system temp folder, removed after the test.
Directory tempDir() {
  final d = Directory.systemTemp.createTempSync('arcana_k4_');
  addTearDown(() => d.deleteSync(recursive: true));
  return d;
}

/// The bytes of the entry [name] in the fixture [rel], read with package:archive.
Uint8List entryBytes(String rel, String name) {
  final archive = ZipDecoder().decodeBytes(fixtureBytes(rel));
  return Uint8List.fromList(
    archive.files.firstWhere((f) => f.name == name).content as List<int>,
  );
}

Matcher importError(ImportErrorKind kind) =>
    isA<ImportException>().having((e) => e.kind, 'kind', kind);

void main() {
  final comic = fixture('cbz/comic.cbz'), plain = fixture('cbz/plain.cbz');

  group('page count', () {
    test('comic.cbz has 3 pages: the __MACOSX entry and ComicInfo.xml are not pages', () {
      expect(cbzPageCountSync(comic), 3);
    });

    test('plain.cbz has 2 pages', () {
      expect(cbzPageCountSync(plain), 2);
    });
  });

  group('page order is the import order', () {
    test('comic.cbz: index 2 is p10, not p2', () {
      const dir = 'Issue 1';
      final p1 = entryBytes('cbz/comic.cbz', '$dir/p1.png');
      final p2 = entryBytes('cbz/comic.cbz', '$dir/p2.png');
      final p10 = entryBytes('cbz/comic.cbz', '$dir/p10.png');
      expect(readCbzPageSync(comic, 0), p1);
      expect(readCbzPageSync(comic, 1), p2);
      expect(readCbzPageSync(comic, 2), p10);
      expect(
        p10,
        isNot(p2),
        reason: 'the two pages differ, so the order is observable',
      );
    });

    test(
      'plain.cbz: 001 before 002, and page 0 is the cover the import chose',
      () {
        expect(
          readCbzPageSync(plain, 0),
          entryBytes('cbz/plain.cbz', '001.png'),
        );
        expect(
          readCbzPageSync(plain, 1),
          entryBytes('cbz/plain.cbz', '002.png'),
        );
        final cover = prepareImportSync(
          plain,
          outDir: tempDir(),
        ).metadata.cover;
        expect(cover, isNotNull);
        expect(readCbzPageSync(plain, 0), cover);
      },
    );
  });

  group('the async versions agree with the sync ones', () {
    test('page counts', () async {
      expect(await cbzPageCount(comic), cbzPageCountSync(comic));
      expect(await cbzPageCount(plain), cbzPageCountSync(plain));
    });

    test('every page of both fixtures', () async {
      for (final f in [comic, plain]) {
        for (var i = 0; i < cbzPageCountSync(f); i++) {
          expect(
            await readCbzPage(f, i),
            readCbzPageSync(f, i),
            reason: '${f.path} page $i',
          );
        }
      }
    });
  });

  group('an index outside the pages is a RangeError', () {
    test('sync', () {
      expect(() => readCbzPageSync(comic, -1), throwsRangeError);
      expect(() => readCbzPageSync(comic, 3), throwsRangeError);
      expect(() => readCbzPageSync(plain, 2), throwsRangeError);
    });

    test('async', () async {
      await expectLater(readCbzPage(comic, -1), throwsRangeError);
      await expectLater(readCbzPage(comic, 3), throwsRangeError);
      await expectLater(readCbzPage(plain, 2), throwsRangeError);
    });
  });

  group('a missing file is ImportErrorKind.io', () {
    test('sync', () {
      final missing = File(
        '${tempDir().path}${Platform.pathSeparator}nope.cbz',
      );
      expect(
        () => cbzPageCountSync(missing),
        throwsA(importError(ImportErrorKind.io)),
      );
      expect(
        () => readCbzPageSync(missing, 0),
        throwsA(importError(ImportErrorKind.io)),
      );
    });

    test('async: the typed error crosses the isolate', () async {
      final missing = File(
        '${tempDir().path}${Platform.pathSeparator}nope.cbz',
      );
      await expectLater(
        cbzPageCount(missing),
        throwsA(importError(ImportErrorKind.io)),
      );
      await expectLater(
        readCbzPage(missing, 0),
        throwsA(importError(ImportErrorKind.io)),
      );
    });
  });

  group('an archive with no image entries is corrupt', () {
    File noPages() {
      final archive = Archive()
        ..addFile(
          ArchiveFile.bytes(
            'readme.txt',
            Uint8List.fromList('hello'.codeUnits),
          ),
        );
      final f = File('${tempDir().path}${Platform.pathSeparator}empty.cbz');
      f.writeAsBytesSync(ZipEncoder().encode(archive));
      return f;
    }

    test('sync', () {
      final f = noPages();
      expect(
        () => cbzPageCountSync(f),
        throwsA(importError(ImportErrorKind.corrupt)),
      );
      expect(
        () => readCbzPageSync(f, 0),
        throwsA(importError(ImportErrorKind.corrupt)),
      );
    });

    test('async', () async {
      final f = noPages();
      await expectLater(
        cbzPageCount(f),
        throwsA(importError(ImportErrorKind.corrupt)),
      );
      await expectLater(
        readCbzPage(f, 0),
        throwsA(importError(ImportErrorKind.corrupt)),
      );
    });
  });

  group('the file is closed afterwards', () {
    File copyOf(File source) {
      final copy = File('${tempDir().path}${Platform.pathSeparator}copy.cbz');
      source.copySync(copy.path);
      return copy;
    }

    test('after a read', () {
      final copy = copyOf(comic);
      readCbzPageSync(copy, 0);
      cbzPageCountSync(copy);
      copy.deleteSync();
      expect(copy.existsSync(), isFalse);
    });

    test('after a failed read', () {
      final copy = copyOf(comic);
      expect(() => readCbzPageSync(copy, 99), throwsRangeError);
      copy.deleteSync();
      expect(copy.existsSync(), isFalse);
    });
  });
}
