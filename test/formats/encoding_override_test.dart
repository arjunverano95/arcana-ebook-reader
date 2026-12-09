import 'dart:io';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import 'helpers.dart';

/// A fresh empty folder under the system temp folder, removed after the test.
Directory tempDir() {
  final d = Directory.systemTemp.createTempSync('arcana_k2_');
  addTearDown(() => d.deleteSync(recursive: true));
  return d;
}

/// The text of every `<p>` of the converted book, in reading order.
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

const cyrillicFirstLine = 'Красавице, которая нюхала';

// The same line when the cp1251 bytes are read as windows-1252.
const mojibakeFirstLine = 'Êðàñàâèöå, êîòîðàÿ íþõàëà';

void main() {
  const pushkin = 'txt/pushkin-cp1251.txt';

  group('R3: picking an encoding converts again with that codec', () {
    // The file opens with "Produced by Leon Kuperman" (ASCII), so the first
    // line that depends on the encoding is the second paragraph. The expected
    // text is the line the file holds at line 14, decoded as windows-1251.
    test('the guess picks windows-1251 for the cp1251 fixture', () {
      final r = prepareImportSync(fixture(pushkin), outDir: tempDir());
      expect(r.warnings, isEmpty);
      final ps = paragraphs(r.readablePath);
      expect(ps[0], 'Produced by Leon Kuperman');
      expect(ps[1], cyrillicFirstLine);
    });

    test(
      'windows-1252 gives mojibake, windows-1251 gives the Russian line',
      () {
        final wrong = prepareImportSync(
          fixture(pushkin),
          outDir: tempDir(),
          encoding: 'windows-1252',
        );
        final wrongText = paragraphs(wrong.readablePath);
        expect(wrongText[0], 'Produced by Leon Kuperman');
        expect(wrongText[1], mojibakeFirstLine);
        expect(wrongText[1], isNot(contains(RegExp('[Ѐ-ӿ]'))));
        expect(
          wrong.warnings,
          isEmpty,
          reason: 'a chosen encoding is not "guessed"',
        );

        final right = prepareImportSync(
          fixture(pushkin),
          outDir: tempDir(),
          encoding: 'windows-1251',
        );
        expect(paragraphs(right.readablePath)[1], cyrillicFirstLine);
        expect(right.warnings, isEmpty);
      },
    );

    test('a second conversion overwrites the first at the same path, leaving no .part', () {
      final dir = tempDir();
      final a = prepareImportSync(
        fixture(pushkin),
        outDir: dir,
        encoding: 'windows-1252',
      );
      expect(paragraphs(a.readablePath)[1], mojibakeFirstLine);
      final b = prepareImportSync(
        fixture(pushkin),
        outDir: dir,
        encoding: 'windows-1251',
      );
      expect(b.readablePath, a.readablePath);
      expect(
        b.readablePath,
        convertedPathFor(b.sha256, converterVersion, booksDir: dir.path),
      );
      expect(paragraphs(b.readablePath)[1], cyrillicFirstLine);
      expect(File('${b.readablePath}.part').existsSync(), isFalse);
      expect(dir.listSync().map((e) => e.path.split(sep).last), [
        '${b.sha256}.v$converterVersion.epub',
      ]);
    });

    test('prepareImport (the isolate entry) takes the argument too', () async {
      final r = await prepareImport(
        fixture(pushkin),
        outDir: tempDir(),
        encoding: 'windows-1251',
      );
      expect(paragraphs(r.readablePath)[1], cyrillicFirstLine);
      final wrong = await prepareImport(
        fixture(pushkin),
        outDir: tempDir(),
        encoding: 'windows-1252',
      );
      expect(paragraphs(wrong.readablePath)[1], mojibakeFirstLine);
    });
  });

  group('R5: the argument reaches PalmDOC; other formats ignore it', () {
    test('PalmDOC text read as utf-16le is not the text read by the guess', () {
      const rel = 'palmdoc/pride-lz77.pdb';
      final guessed = paragraphs(
        prepareImportSync(fixture(rel), outDir: tempDir()).readablePath,
      ).join('\n');
      final forced = paragraphs(
        prepareImportSync(
          fixture(rel),
          outDir: tempDir(),
          encoding: 'utf-16le',
        ).readablePath,
      ).join('\n');
      expect(guessed, contains('It is a truth universally acknowledged'));
      expect(forced, isNot(contains('It is a truth universally acknowledged')));
      expect(forced, isNot(guessed));
    });

    test('PalmDOC text read as utf-8 matches the guess', () {
      const rel = 'palmdoc/pride-lz77.pdb';
      final guessed = prepareImportSync(fixture(rel), outDir: tempDir());
      final chosen = prepareImportSync(
        fixture(rel),
        outDir: tempDir(),
        encoding: 'utf-8',
      );
      expect(paragraphs(chosen.readablePath), paragraphs(guessed.readablePath));
    });

    for (final rel in const [
      'fb2/pride.fb2',
      'fb2zip/pride.fb2.zip',
      'mobi7/alice.mobi',
      'kf8/alice.azw3',
    ]) {
      test('$rel converts to the same bytes with an encoding given', () {
        final plain = prepareImportSync(fixture(rel), outDir: tempDir());
        final given = prepareImportSync(
          fixture(rel),
          outDir: tempDir(),
          encoding: 'windows-1251',
        );
        expect(given.converted, isTrue);
        expect(
          File(given.readablePath).readAsBytesSync(),
          File(plain.readablePath).readAsBytesSync(),
        );
      });
    }

    test('an EPUB is still read in place', () {
      final r = prepareImportSync(
        fixture('epub/alice.epub'),
        outDir: tempDir(),
        encoding: 'windows-1251',
      );
      expect(r.converted, isFalse);
      expect(r.readablePath, fixture('epub/alice.epub').path);
    });
  });

  group('the label is resolved before any I/O', () {
    final small = scratch(
      'encoding-override/small.txt',
      'A short line.\n\nAnother one.\n'.codeUnits,
    );

    for (final label in const [
      'utf-8',
      'utf-16le',
      'utf-16be',
      'windows-1252',
      'windows-1250',
      'windows-1251',
      'koi8-r',
      'shift_jis',
      'euc-jp',
      'gbk',
      'euc-kr',
    ]) {
      test('"$label" resolves', () {
        final r = prepareImportSync(small, outDir: tempDir(), encoding: label);
        expect(r.format, BookFormat.txt);
        expect(File(r.readablePath).existsSync(), isTrue);
      });
    }

    for (final label in const ['big5', 'nope', '']) {
      test('"$label" is an ArgumentError and writes nothing', () {
        final out = Directory('${tempDir().path}${sep}never-created');
        expect(
          () => prepareImportSync(small, outDir: out, encoding: label),
          throwsArgumentError,
        );
        expect(out.existsSync(), isFalse);
      });
      test('"$label" is an ArgumentError even when the source is missing', () {
        final gone = File('${tempDir().path}${sep}missing.txt');
        expect(
          () => prepareImportSync(gone, outDir: tempDir(), encoding: label),
          throwsArgumentError,
        );
      });
    }

    test('prepareImport rejects an unknown label too', () async {
      await expectLater(
        prepareImport(small, outDir: tempDir(), encoding: 'big5'),
        throwsArgumentError,
      );
    });
  });
}
