import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/formats.dart'
    show ImportErrorKind, ImportException;
import 'package:arcana_ebook_reader/reader/pdf/pdf_import_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' show PdfException, PdfPasswordException;

class FakeProbe implements PdfProbe {
  FakeProbe({this.pageCount = 3, this.png, this.renderThrows = false});

  @override
  final int pageCount;
  final Uint8List? png;
  final bool renderThrows;

  final List<int> renderWidths = [];
  int disposeCount = 0;

  @override
  Future<Uint8List?> renderFirstPagePng({required int width}) async {
    renderWidths.add(width);
    if (renderThrows) throw StateError('render failed');
    return png;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

PdfProbeOpener _opens(FakeProbe probe) =>
    (file) async => probe;

PdfProbeOpener _throws(Object error) =>
    (file) async => throw error;

final _file = File('book.pdf');
final _png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);

Future<ImportException> _refused(PdfProbeOpener open) async {
  try {
    await checkPdfImport(_file, open: open);
  } on ImportException catch (e) {
    return e;
  }
  fail('expected an ImportException');
}

void main() {
  group('a PDF that needs a user password', () {
    test('is refused as protected', () async {
      final e = await _refused(
        _throws(
          const PdfPasswordException(
            'No password supplied by PasswordProvider.',
          ),
        ),
      );
      expect(e.kind, ImportErrorKind.drmProtected);
      expect(e.detected, 'pdf');
      expect(e.message, contains('password'));
    });
  });

  group('a PDF that opens', () {
    test('returns the page count and a PNG cover', () async {
      final probe = FakeProbe(pageCount: 3, png: _png);
      final result = await checkPdfImport(_file, open: _opens(probe));
      expect(result.pageCount, 3);
      expect(result.cover, _png);
      expect(result.coverMediaType, 'image/png');
    });

    test('asks the renderer for pdfCoverWidthPx, exactly once', () async {
      final probe = FakeProbe(png: _png);
      await checkPdfImport(_file, open: _opens(probe));
      expect(pdfCoverWidthPx, 360);
      expect(probe.renderWidths, [360]);
    });
  });

  group('a PDF pdfrx cannot open', () {
    test('a PdfException is corrupt', () async {
      final e = await _refused(
        _throws(
          const PdfException(
            'Failed to load PDF document (FPDF_ERR_FORMAT).',
            3,
          ),
        ),
      );
      expect(e.kind, ImportErrorKind.corrupt);
      expect(e.detected, 'pdf');
      expect(e.message, contains('FPDF_ERR_FORMAT'));
    });

    test('any other failure is corrupt', () async {
      final e = await _refused(_throws(Exception('boom')));
      expect(e.kind, ImportErrorKind.corrupt);
      expect(e.detected, 'pdf');
      expect(e.message, contains('boom'));
    });

    test('an ImportException from the opener is rethrown unchanged', () async {
      const original = ImportException(ImportErrorKind.tooLarge, 'too big');
      final e = await _refused(_throws(original));
      expect(identical(e, original), isTrue);
    });
  });

  group('the cover is best effort', () {
    test('a render that throws leaves no cover and no error', () async {
      final probe = FakeProbe(pageCount: 5, renderThrows: true);
      final result = await checkPdfImport(_file, open: _opens(probe));
      expect(result.cover, isNull);
      expect(result.coverMediaType, isNull);
      expect(result.pageCount, 5);
    });

    test('a render that returns null leaves no cover', () async {
      final result = await checkPdfImport(_file, open: _opens(FakeProbe()));
      expect(result.cover, isNull);
      expect(result.coverMediaType, isNull);
      expect(result.pageCount, 3);
    });

    test('a render that returns empty bytes leaves no cover', () async {
      final result = await checkPdfImport(
        _file,
        open: _opens(FakeProbe(png: Uint8List(0))),
      );
      expect(result.cover, isNull);
      expect(result.coverMediaType, isNull);
    });
  });

  group('a PDF with no pages', () {
    test('is corrupt and never rendered', () async {
      final probe = FakeProbe(pageCount: 0, png: _png);
      final e = await _refused(_opens(probe));
      expect(e.kind, ImportErrorKind.corrupt);
      expect(e.detected, 'pdf');
      expect(probe.renderWidths, isEmpty);
    });
  });

  group('the probe is disposed exactly once', () {
    test('on success', () async {
      final probe = FakeProbe(png: _png);
      await checkPdfImport(_file, open: _opens(probe));
      expect(probe.disposeCount, 1);
    });

    test('on a render failure', () async {
      final probe = FakeProbe(renderThrows: true);
      await checkPdfImport(_file, open: _opens(probe));
      expect(probe.disposeCount, 1);
    });

    test('on 0 pages', () async {
      final probe = FakeProbe(pageCount: 0);
      await _refused(_opens(probe));
      expect(probe.disposeCount, 1);
    });
  });
}
