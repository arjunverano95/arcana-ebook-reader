import 'dart:io';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/formats/readable_file.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import 'helpers.dart';

/// A fresh empty folder under the system temp folder, removed after the test.
Directory tempDir() {
  final d = Directory.systemTemp.createTempSync('arcana_k2_');
  addTearDown(() => d.deleteSync(recursive: true));
  return d;
}

String sha256OfFile(String path) =>
    sha256.convert(File(path).readAsBytesSync()).toString();

List<String> paragraphs(String epubPath) {
  final s = expectValidEpub(epubPath);
  return [
    for (final doc in s.spine)
      for (final p in XmlDocument.parse(
        s.docs[doc]!,
      ).findAllElements('p', namespace: '*'))
        p.innerText,
  ];
}

void main() {
  // AC2: a book converted again after its file is lost is byte-identical to
  // the first conversion, so a saved CFI still points at the same text.
  group('AC2 determinism: ensureConverted rebuilds a byte-identical EPUB', () {
    final cases = <String, String>{
      'txt': 'txt/pride-utf8.txt',
      'txt (windows-1251)': 'txt/pushkin-cp1251.txt',
      'palmDoc': 'palmdoc/pride-lz77.pdb',
      'mobi7': 'mobi7/alice.mobi',
      'kf8': 'kf8/alice.azw3',
      'fb2': 'fb2/pride.fb2',
      'fb2Zip': 'fb2zip/pride.fb2.zip',
    };
    for (final MapEntry(key: name, value: rel) in cases.entries) {
      test('$name: $rel', () async {
        final a = tempDir(), b = tempDir();
        final r = prepareImportSync(fixture(rel), outDir: a);
        expect(r.converterVersion, isNotNull);
        final expected = convertedPathFor(
          r.sha256,
          r.converterVersion!,
          booksDir: b.path,
        );
        expect(
          File(expected).existsSync(),
          isFalse,
          reason: 'dir B starts empty',
        );

        final path = await ensureConverted(
          fixture(rel),
          contentHash: r.sha256,
          converterVersion: r.converterVersion,
          outDir: b,
        );

        expect(path, expected);
        expect(sha256OfFile(path), sha256OfFile(r.readablePath));
        expect(
          File(path).readAsBytesSync(),
          File(r.readablePath).readAsBytesSync(),
        );
      });
    }
  });

  group('a file already there is returned without reading the source', () {
    test('the bytes are left alone', () async {
      final dir = tempDir();
      final r = prepareImportSync(fixture('fb2/pride.fb2'), outDir: tempDir());
      final path = convertedPathFor(
        r.sha256,
        r.converterVersion!,
        booksDir: dir.path,
      );
      File(path).writeAsBytesSync([1, 2, 3, 4]);
      final got = await ensureConverted(
        fixture('fb2/pride.fb2'),
        contentHash: r.sha256,
        converterVersion: r.converterVersion,
        outDir: dir,
      );
      expect(got, path);
      expect(File(path).readAsBytesSync(), [
        1,
        2,
        3,
        4,
      ], reason: 'no conversion ran');
      expect(dir.listSync(), hasLength(1));
    });

    test('a source that does not exist is not read', () async {
      final dir = tempDir();
      final path = convertedPathFor(
        'a' * 64,
        converterVersion,
        booksDir: dir.path,
      );
      File(path).writeAsBytesSync([9]);
      final gone = File('${tempDir().path}${sep}gone.txt');
      expect(
        await ensureConverted(
          gone,
          contentHash: 'a' * 64,
          converterVersion: converterVersion,
          outDir: dir,
        ),
        path,
      );
      expect(File(path).readAsBytesSync(), [9]);
    });

    test('another converter version is not the same file', () async {
      final dir = tempDir();
      final r = prepareImportSync(fixture('fb2/pride.fb2'), outDir: tempDir());
      final other = convertedPathFor(
        r.sha256,
        r.converterVersion! + 1,
        booksDir: dir.path,
      );
      File(other).writeAsBytesSync([7]);
      final got = await ensureConverted(
        fixture('fb2/pride.fb2'),
        contentHash: r.sha256,
        converterVersion: r.converterVersion,
        outDir: dir,
      );
      expect(
        got,
        convertedPathFor(r.sha256, r.converterVersion!, booksDir: dir.path),
      );
      expect(got, isNot(other));
      expect(File(got).existsSync(), isTrue);
      expect(File(other).readAsBytesSync(), [7]);
    });
  });

  group('without the hash or the version it converts', () {
    for (final (hashGiven, versionGiven) in const [
      (false, true),
      (true, false),
      (false, false),
    ]) {
      test(
        'hash ${hashGiven ? 'given' : 'null'}, version ${versionGiven ? 'given' : 'null'}',
        () async {
          final dir = tempDir();
          final r = prepareImportSync(
            fixture('fb2/pride.fb2'),
            outDir: tempDir(),
          );
          final path = convertedPathFor(
            r.sha256,
            r.converterVersion!,
            booksDir: dir.path,
          );
          File(path).writeAsBytesSync([
            1,
            2,
            3,
          ]); // would be returned if the shortcut applied
          final got = await ensureConverted(
            fixture('fb2/pride.fb2'),
            contentHash: hashGiven ? r.sha256 : null,
            converterVersion: versionGiven ? r.converterVersion : null,
            outDir: dir,
          );
          expect(got, path);
          expect(
            File(got).readAsBytesSync(),
            File(r.readablePath).readAsBytesSync(),
          );
        },
      );
    }

    test('into an empty folder', () async {
      final dir = tempDir();
      final got = await ensureConverted(
        fixture('txt/pride-utf8.txt'),
        contentHash: null,
        converterVersion: null,
        outDir: dir,
      );
      expect(got.startsWith(dir.path), isTrue);
      expectValidEpub(got);
    });
  });

  group('failures are typed', () {
    test(
      'a missing source with no file present is ImportErrorKind.io',
      () async {
        final dir = tempDir();
        final gone = File('${tempDir().path}${sep}gone.txt');
        await expectLater(
          ensureConverted(
            gone,
            contentHash: 'b' * 64,
            converterVersion: converterVersion,
            outDir: dir,
          ),
          throwsA(isImportError(ImportErrorKind.io)),
        );
        await expectLater(
          ensureConverted(
            gone,
            contentHash: null,
            converterVersion: null,
            outDir: dir,
          ),
          throwsA(isImportError(ImportErrorKind.io)),
        );
        expect(dir.listSync(), isEmpty);
      },
    );
  });

  group('the encoding choice lives only in the file', () {
    test('a rebuild after an override guesses again', () async {
      final b = tempDir(), c = tempDir();
      final r = prepareImportSync(
        fixture('txt/pushkin-cp1251.txt'),
        outDir: b,
        encoding: 'windows-1252',
      );
      expect(
        paragraphs(r.readablePath)[1],
        startsWith('Ê'),
        reason: 'the override is in the file',
      );

      final rebuilt = await ensureConverted(
        fixture('txt/pushkin-cp1251.txt'),
        contentHash: r.sha256,
        converterVersion: r.converterVersion,
        outDir: c,
      );
      expect(paragraphs(rebuilt)[1], 'Красавице, которая нюхала');
    });

    test('while the file is there the override is kept', () async {
      final b = tempDir();
      final r = prepareImportSync(
        fixture('txt/pushkin-cp1251.txt'),
        outDir: b,
        encoding: 'windows-1252',
      );
      final same = await ensureConverted(
        fixture('txt/pushkin-cp1251.txt'),
        contentHash: r.sha256,
        converterVersion: r.converterVersion,
        outDir: b,
      );
      expect(same, r.readablePath);
      expect(paragraphs(same)[1], startsWith('Ê'));
    });
  });
}
