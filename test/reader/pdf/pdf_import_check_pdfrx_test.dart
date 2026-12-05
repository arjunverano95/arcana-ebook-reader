import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/formats.dart'
    show ImportErrorKind, ImportException;
import 'package:arcana_ebook_reader/reader/pdf/pdf_import_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument, PdfOutlineNode, Pdfrx;

import 'pdf_fixtures.dart';

late Directory _dir;

Future<File> _write(String name, Uint8List bytes) =>
    writePdf(_dir, name, bytes);

Future<ImportException> _refused(File file) async {
  try {
    await checkPdfImport(file);
  } on ImportException catch (e) {
    return e;
  }
  fail('expected an ImportException');
}

int _u32(Uint8List b, int at) =>
    ByteData.sublistView(b).getUint32(at, Endian.big);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    _dir = await Directory.systemTemp.createTemp('arcana_pdf_');
    // The check calls pdfrxFlutterInitialize(), which would otherwise ask path_provider (no plugin under flutter_test).
    Pdfrx.cacheDirectoryPath = '${_dir.path}${Platform.pathSeparator}cache';
  });

  tearDownAll(() async {
    await _dir.delete(recursive: true);
  });

  test(
    'a plain PDF gives its page count and a 360 px wide PNG cover',
    () async {
      final result = await checkPdfImport(
        await _write('plain.pdf', plainPdf()),
      );
      expect(result.pageCount, 1);
      expect(result.coverMediaType, 'image/png');
      final cover = result.cover!;
      expect(cover.sublist(0, 8), [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
      ]);
      expect(_u32(cover, 16), pdfCoverWidthPx);
      expect(_u32(cover, 16), 360);
      expect(_u32(cover, 20), 540);
    },
  );

  test('an owner-password-only PDF is accepted', () async {
    final result = await checkPdfImport(
      await _write('owner_only.pdf', ownerPasswordOnlyPdf()),
    );
    expect(result.pageCount, 1);
  });

  test('a user-password PDF is refused as protected', () async {
    final e = await _refused(await _write('user_pw.pdf', userPasswordPdf()));
    expect(e.kind, ImportErrorKind.drmProtected);
    expect(e.detected, 'pdf');
  });

  test(
    'a broken PDF is refused as corrupt, and pdfrx itself fails on it',
    () async {
      final file = await _write('broken.pdf', brokenPdf());
      await expectLater(
        PdfDocument.openFile(
          file.path,
          passwordProvider: () => null,
          firstAttemptByEmptyPassword: true,
        ),
        throwsException,
      );
      final e = await _refused(file);
      expect(e.kind, ImportErrorKind.corrupt);
      expect(e.detected, 'pdf');
    },
  );

  group('control: the encrypted fixtures are valid encrypted PDFs', () {
    test('the user-password PDF opens with its password', () async {
      final file = await _write('user_pw_control.pdf', userPasswordPdf());
      final doc = await PdfDocument.openFile(
        file.path,
        passwordProvider: () => 'secret',
        firstAttemptByEmptyPassword: false,
      );
      try {
        expect(doc.pages.length, 1);
      } finally {
        await doc.dispose();
      }
    });

    test('the owner-only PDF opens with its owner password', () async {
      final file = await _write(
        'owner_only_control.pdf',
        ownerPasswordOnlyPdf(),
      );
      final doc = await PdfDocument.openFile(
        file.path,
        passwordProvider: () => 'owner',
        firstAttemptByEmptyPassword: false,
      );
      try {
        expect(doc.pages.length, 1);
      } finally {
        await doc.dispose();
      }
    });
  });

  test(
    'an outlined PDF opens through the check, and pdfrx reads its outline back',
    () async {
      final file = await _write('outlined.pdf', outlinedPdf());
      expect((await checkPdfImport(file)).pageCount, 5);

      final doc = await PdfDocument.openFile(file.path);
      try {
        final outline = await doc.loadOutline();
        expect(outline.map((n) => n.title), [
          'Chapter One',
          'Chapter Two',
          'Chapter Three',
        ]);
        expect(outline.map((n) => n.dest?.pageNumber), [1, 3, 5]);
        final PdfOutlineNode two = outline[1];
        expect(two.children.map((n) => n.title), ['Part A']);
        expect(two.children.single.dest?.pageNumber, 4);
        expect(outline[0].children, isEmpty);
        expect(outline[2].children, isEmpty);
      } finally {
        await doc.dispose();
      }

      final plain = await PdfDocument.openFile(
        (await _write('plain_outline.pdf', plainPdf())).path,
      );
      try {
        expect(await plain.loadOutline(), isEmpty);
      } finally {
        await plain.dispose();
      }
    },
  );

  group('the generators are deterministic', () {
    final generators = <String, Uint8List Function()>{
      'plainPdf': plainPdf,
      'plainPdf(pages: 3)': () => plainPdf(pages: 3),
      'outlinedPdf': outlinedPdf,
      'ownerPasswordOnlyPdf': ownerPasswordOnlyPdf,
      'userPasswordPdf': userPasswordPdf,
      'brokenPdf': brokenPdf,
    };
    generators.forEach((name, generate) {
      test(name, () => expect(generate(), generate()));
    });
  });
}
