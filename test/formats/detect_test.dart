import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

int _rec0(Uint8List b) => (b[78] << 24) | (b[79] << 16) | (b[80] << 8) | b[81];

Uint8List _patch16(Uint8List b, int at, int v) => Uint8List.fromList(b)
  ..[at] = v >> 8
  ..[at + 1] = v & 0xFF;

void main() {
  group('detects every fixture by content', () {
    for (final MapEntry(key: rel, value: format) in fixtureFormats.entries) {
      test('$rel -> ${format.name}', () async {
        expect((await detectFormat(fixture(rel))).format, format);
      });
    }
  });

  group('a wrong or missing extension changes nothing', () {
    const wrong = ['pdf', 'epub', 'txt', 'mobi', 'cbz', 'fb2', 'zip', 'jpg'];
    var k = 0;
    for (final MapEntry(key: format, value: rel) in onePerFormat.entries) {
      final base = rel.split('/').last.split('.').first;
      final ext = wrong[k++ % wrong.length];
      test('$rel imports as ${format.name} named "$base.$ext" and "$base"', () {
        final bytes = fixtureBytes(rel);
        final a = imp(scratch('wrongext/$base.$ext', bytes), out: 'wrongext');
        final b = imp(scratch('noext/$base', bytes), out: 'noext');
        expect(a.format, format);
        expect(b.format, format);
        expect(a.sha256, b.sha256);
        if (format == BookFormat.txt) {
          // A text book is titled by its file name, and only book extensions
          // are stripped from it.
          expect(a.metadata.title, titleFromFileName('$base.$ext'));
          expect(b.metadata.title, base);
        } else {
          expect(a.metadata.title, b.metadata.title);
        }
      });
    }
  });

  group('not an ebook: unknownFormat', () {
    final cases = <String, List<int>>{
      'PNG image': [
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
      'JPEG image': [0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(64, 1)],
      'random bytes': List.generate(4096, (i) => Random(7).nextInt(256)),
      'ELF executable': [
        0x7F,
        0x45,
        0x4C,
        0x46,
        2,
        1,
        1,
        ...List.filled(64, 0),
      ],
      'Windows executable': [0x4D, 0x5A, 0x90, 0, ...List.filled(64, 0)],
      'gzip': [0x1F, 0x8B, 8, 0, ...List.filled(64, 0)],
      'SQLite database': [
        ...ascii.encode('SQLite format 3'),
        0,
        ...List.filled(64, 0),
      ],
      'MP3 audio': [...ascii.encode('ID3'), 4, 0, ...List.filled(64, 0)],
      'a ZIP of other files': zipBytes({
        'a.bin': List.filled(100, 3),
        'b.dat': List.filled(80, 4),
      }),
      'an empty ZIP': [0x50, 0x4B, 5, 6, ...List.filled(18, 0)],
      'XML that is not FictionBook': utf8.encode(
        '<?xml version="1.0"?><catalog><book id="1"/></catalog>',
      ),
      'text with NUL bytes': [
        ...utf8.encode('hello world '),
        0,
        0,
        0,
        ...utf8.encode(' more'),
        0,
      ],
    };
    for (final MapEntry(key: name, value: bytes) in cases.entries) {
      test(name, () {
        final e = importError(
          scratch('unknown/${name.replaceAll(' ', '_')}.epub', bytes),
        );
        expect(e, isImportError(ImportErrorKind.unknownFormat));
        expectAnticipated(e);
      });
    }
  });

  group('a known format we do not import: unsupportedFormat', () {
    final cases = <String, (List<int>, String)>{
      'CBR (RAR)': (
        [...ascii.encode('Rar!'), 0x1A, 7, 0, ...List.filled(32, 0)],
        'cbr',
      ),
      'CB7 (7-Zip)': (
        [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C, ...List.filled(32, 0)],
        'cb7',
      ),
      'DjVu': ([...ascii.encode('AT&TFORM'), ...List.filled(32, 0)], 'djvu'),
      'Microsoft LIT': (
        [...ascii.encode('ITOLITLS'), ...List.filled(32, 0)],
        'lit',
      ),
      'KFX container': (
        [...ascii.encode('CONT'), 2, 0, ...List.filled(32, 0)],
        'kfx',
      ),
      'HTML': (
        utf8.encode(
          '<!DOCTYPE html>\n<html><head><title>x</title></head><body><p>x</p></body></html>',
        ),
        'html',
      ),
      'RTF': (
        utf8.encode(r'{\rtf1\ansi\deff0 {\fonttbl {\f0 Times;}} Hello}'),
        'rtf',
      ),
      'ODT': (
        zipBytes(
          {
            'mimetype': 'application/vnd.oasis.opendocument.text'.codeUnits,
            'content.xml': '<x/>'.codeUnits,
          },
          stored: {'mimetype'},
        ),
        'odf',
      ),
    };
    for (final MapEntry(key: name, value: (bytes, detected)) in cases.entries) {
      test(name, () {
        final e = importError(
          scratch('unsupported/${name.split(' ').first}.txt', bytes),
        );
        expect(
          e,
          isImportError(ImportErrorKind.unsupportedFormat, detected: detected),
        );
      });
    }
    test('DOCX', () {
      final e = importError(
        scratch(
          'unsupported/report.cbz',
          zipBytes({
            '[Content_Types].xml': '<Types/>'.codeUnits,
            'word/document.xml': '<w/>'.codeUnits,
          }),
        ),
      );
      expect(e.kind, ImportErrorKind.unsupportedFormat);
      expect(e.detected, anyOf('docx', 'ooxml'));
    });
    test('eReader PDB', () {
      final pdb = Uint8List.fromList(fixtureBytes('palmdoc/pride-none.pdb'))
        ..setRange(60, 68, ascii.encode('PNRdPPrs'));
      expect(
        importError(scratch('unsupported/ereader.pdb', pdb)),
        isImportError(ImportErrorKind.unsupportedFormat, detected: 'ereader'),
      );
    });
    test('Big5 text is refused at decode time, not imported as mojibake', () {
      expect(
        importError(fixture('txt/xiyouji-big5.txt')),
        isImportError(ImportErrorKind.unsupportedFormat, detected: 'txt-big5'),
      );
    });
  });

  group('DRM is refused: drmProtected', () {
    test('EPUB with Adobe rights.xml', () {
      final e = importError(
        scratch(
          'drm/adobe.epub',
          miniEpub(extra: {'META-INF/rights.xml': '<rights/>'}),
        ),
      );
      expect(e, isImportError(ImportErrorKind.drmProtected));
    });
    test('EPUB with a Readium LCP licence', () {
      expect(
        importError(
          scratch(
            'drm/lcp.epub',
            miniEpub(extra: {'META-INF/license.lcpl': '{}'}),
          ),
        ),
        isImportError(ImportErrorKind.drmProtected),
      );
    });
    test('EPUB with AES-encrypted content', () {
      const enc =
          '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
          '<enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes256-cbc"/>'
          '<enc:CipherData><enc:CipherReference URI="OEBPS/c.xhtml"/></enc:CipherData></enc:EncryptedData></encryption>';
      expect(
        importError(
          scratch(
            'drm/aes.epub',
            miniEpub(extra: {'META-INF/encryption.xml': enc}),
          ),
        ),
        isImportError(ImportErrorKind.drmProtected),
      );
    });
    test('EPUB with only IDPF font obfuscation is not DRM', () {
      const enc =
          '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
          '<enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>'
          '<enc:CipherData><enc:CipherReference URI="OEBPS/font.otf"/></enc:CipherData></enc:EncryptedData></encryption>';
      final r = imp(
        scratch(
          'drm/fonts.epub',
          miniEpub(extra: {'META-INF/encryption.xml': enc}),
        ),
      );
      expect(r.format, BookFormat.epub);
      expect(r.metadata.title, 'Mini');
    });
    for (final rel in ['mobi7/alice.mobi', 'kf8/alice.azw3']) {
      test('$rel with MOBI encryption set', () {
        final b = fixtureBytes(rel);
        final e = importError(
          scratch('drm/${rel.split('/').last}', _patch16(b, _rec0(b) + 12, 2)),
        );
        expect(e, isImportError(ImportErrorKind.drmProtected));
      });
    }
    test('a CBZ whose pages are encrypted ZIP entries', () {
      final z = zipBytes(
        {'001.png': List.filled(10, 1), '002.png': List.filled(10, 2)},
        stored: {'001.png', '002.png'},
      );
      // set the "encrypted" flag (bit 0 of the general-purpose flags) in every header
      final b = Uint8List.fromList(z);
      for (var i = 0; i + 4 < b.length; i++) {
        if (b[i] == 0x50 &&
            b[i + 1] == 0x4B &&
            b[i + 2] == 3 &&
            b[i + 3] == 4) {
          b[i + 6] |= 1;
        }
        if (b[i] == 0x50 &&
            b[i + 1] == 0x4B &&
            b[i + 2] == 1 &&
            b[i + 3] == 2) {
          b[i + 8] |= 1;
        }
      }
      expect(
        importError(scratch('drm/locked.cbz', b)),
        isImportError(ImportErrorKind.drmProtected),
      );
    });
  });

  group(
    'HUFF/CDIC (no public-domain sample exists): unsupportedCompression',
    () {
      for (final rel in [
        'mobi7/alice.mobi',
        'kf8/alice.azw3',
        'palmdoc/pride-none.pdb',
      ]) {
        test(rel, () {
          final b = fixtureBytes(rel);
          final e = importError(
            scratch(
              'huff/${rel.split('/').last}',
              _patch16(b, _rec0(b), 17480),
            ),
          );
          expect(e, isImportError(ImportErrorKind.unsupportedCompression));
          expect(e.message, contains('HUFF/CDIC'));
        });
      }
    },
  );
}
