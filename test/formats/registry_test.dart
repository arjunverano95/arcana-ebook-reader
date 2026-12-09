import 'dart:io';

import 'package:arcana_ebook_reader/formats/formats.dart'
    show
        BookFormat,
        ImportErrorKind,
        ImportException,
        ReaderKind,
        prepareImportSync;
import 'package:arcana_ebook_reader/formats/registry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

HandlerResult _unusedHandler(FormatInput input) => throw UnimplementedError(
  'the v1 gate stops the import before any handler runs',
);

void main() {
  group('the format ids', () {
    const ids = {'epub', 'pdf', 'txt', 'kf8', 'mobi', 'fb2', 'cbz'};

    test('FormatIds holds the seven ids', () {
      expect({
        FormatIds.epub,
        FormatIds.pdf,
        FormatIds.txt,
        FormatIds.kf8,
        FormatIds.mobi,
        FormatIds.fb2,
        FormatIds.cbz,
      }, ids);
    });
    test('the registry has one entry per id, keyed by its own id', () {
      expect(formatRegistry.keys.toSet(), ids);
      for (final MapEntry(key: id, value: entry) in formatRegistry.entries) {
        expect(entry.id, id);
        expect(entry.displayName, isNotEmpty);
      }
    });
    test('v1Formats holds all seven', () {
      expect(v1Formats, ids);
      for (final id in ids) {
        expect(isFormatEnabled(id), isTrue, reason: id);
      }
      expect(isFormatEnabled('docx'), isFalse);
    });
  });

  group('BookFormat -> registry entry', () {
    const expected = <BookFormat, String>{
      BookFormat.epub: 'epub',
      BookFormat.pdf: 'pdf',
      BookFormat.mobi7: 'mobi',
      BookFormat.palmDoc: 'mobi',
      BookFormat.kf8: 'kf8',
      BookFormat.fb2: 'fb2',
      BookFormat.fb2Zip: 'fb2',
      BookFormat.txt: 'txt',
      BookFormat.cbz: 'cbz',
    };
    test(
      'mobi7 and palmDoc are mobi, fb2Zip is fb2, the rest keep their name',
      () {
        expect(
          expected.keys.toSet(),
          BookFormat.values.toSet(),
          reason: 'every BookFormat is mapped',
        );
        for (final MapEntry(key: format, value: id) in expected.entries) {
          expect(entryForFormat(format).id, id, reason: format.name);
          expect(entryForFormat(format).formats, contains(format));
        }
        for (final format in BookFormat.values.where(
          (f) => !const {
            BookFormat.mobi7,
            BookFormat.palmDoc,
            BookFormat.fb2Zip,
          }.contains(f),
        )) {
          expect(entryForFormat(format).id, format.name);
        }
      },
    );
    test('each entry names its reader and whether it converts', () {
      for (final id in const ['epub', 'pdf', 'cbz']) {
        expect(formatRegistry[id]!.converts, isFalse, reason: id);
      }
      for (final id in const ['txt', 'kf8', 'mobi', 'fb2']) {
        expect(formatRegistry[id]!.converts, isTrue, reason: id);
        expect(formatRegistry[id]!.reader, ReaderKind.epub, reason: id);
      }
      expect(formatRegistry['pdf']!.reader, ReaderKind.pdf);
      expect(formatRegistry['cbz']!.reader, ReaderKind.cbz);
    });
  });

  group('the v1 gate (E1)', () {
    const outside = FormatEntry(
      id: 'zzz',
      displayName: 'Zed Format',
      formats: {BookFormat.txt},
      reader: ReaderKind.epub,
      converts: false,
      handler: _unusedHandler,
    );

    test('a format outside v1Formats is refused as unsupportedFormat', () {
      expect(v1Formats, isNot(contains('zzz')));
      expect(
        () => ensureFormatEnabled(outside),
        throwsA(
          isA<ImportException>()
              .having((e) => e.kind, 'kind', ImportErrorKind.unsupportedFormat)
              .having(
                (e) => e.message,
                'message',
                'Zed Format files are not supported yet',
              )
              .having((e) => e.detected, 'detected', 'zzz'),
        ),
      );
    });
    test('every registry entry passes the gate today', () {
      for (final entry in formatRegistry.values) {
        ensureFormatEnabled(entry);
      }
    });
  });

  group('converted output is named by convertedPathFor', () {
    test('converterVersion is 1', () {
      expect(converterVersion, 1);
    });
    test('<dir><sep>abc.v1.epub, with and without a trailing separator', () {
      final d = '$scratchRoot${sep}books';
      expect(convertedPathFor('abc', 1, booksDir: d), '$d${sep}abc.v1.epub');
      expect(
        convertedPathFor('abc', 1, booksDir: '$d$sep'),
        '$d${sep}abc.v1.epub',
      );
      expect(convertedPathFor('abc', 1, booksDir: '$d/'), '$d/abc.v1.epub');
    });
    test('the version is part of the name', () {
      expect(
        convertedPathFor('abc', 2, booksDir: 'b'),
        isNot(convertedPathFor('abc', 1, booksDir: 'b')),
      );
      expect(
        convertedPathFor('abc', 2, booksDir: 'b').split(RegExp(r'[\\/]')).last,
        'abc.v2.epub',
      );
    });

    test('every import writes where convertedPathFor says, and reads in place otherwise', () {
      final out = outDir('registry');
      final converted = <BookFormat>{}, inPlace = <BookFormat>{};
      for (final MapEntry(key: rel, value: format) in fixtureFormats.entries) {
        if (rel.contains('big5')) continue; // refused: Big5 is not decoded
        final r = prepareImportSync(fixture(rel), outDir: out);
        expect(r.format, format, reason: rel);
        if (entryForFormat(format).converts) {
          converted.add(format);
          expect(r.converted, isTrue, reason: rel);
          expect(r.converterVersion, 1, reason: rel);
          expect(
            r.readablePath,
            convertedPathFor(r.sha256, converterVersion, booksDir: out.path),
            reason: rel,
          );
          expect(
            r.readablePath.split(sep).last,
            '${r.sha256}.v1.epub',
            reason: rel,
          );
          expect(File(r.readablePath).existsSync(), isTrue, reason: rel);
          expect(
            File('${r.readablePath}.part').existsSync(),
            isFalse,
            reason: rel,
          );
        } else {
          inPlace.add(format);
          expect(r.converted, isFalse, reason: rel);
          expect(r.converterVersion, isNull, reason: rel);
          expect(r.readablePath, fixture(rel).path, reason: rel);
        }
      }
      expect(converted, {
        BookFormat.txt,
        BookFormat.palmDoc,
        BookFormat.mobi7,
        BookFormat.kf8,
        BookFormat.fb2,
        BookFormat.fb2Zip,
      });
      expect(inPlace, {BookFormat.epub, BookFormat.pdf, BookFormat.cbz});
    });
  });
}
