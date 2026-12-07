import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

int _u32(Uint8List b, int at) =>
    (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3];

/// Offset of PDB record [i].
int _rec(Uint8List b, int i) => _u32(b, 78 + i * 8);

void _expectFailsCleanly(
  Uint8List bytes,
  String name,
  Set<ImportErrorKind> kinds,
) {
  final e = importError(scratch(name, bytes), out: 'robust');
  expect(kinds, contains(e.kind), reason: '$name: $e');
  expectAnticipated(e);
}

/// Imports a damaged file: it must either fail with an anticipated
/// [ImportException] or produce a valid book. A mutated KF8 can turn a
/// `<a href="kindle:...">` into plain text, so the `kindle:` check is for the
/// undamaged fixtures only.
void _survives(Uint8List bytes, String name) {
  try {
    final r = imp(scratch(name, bytes), out: 'fuzz');
    if (r.converted) expectValidEpub(r.readablePath, kindleUris: false);
  } on ImportException catch (e) {
    expectAnticipated(e);
  }
}

void main() {
  group('0-byte file, under every extension: empty', () {
    for (final ext in [
      'epub',
      'pdf',
      'mobi',
      'azw',
      'azw3',
      'prc',
      'pdb',
      'fb2',
      'fb2.zip',
      'txt',
      'cbz',
      '',
    ]) {
      test('"empty${ext.isEmpty ? '' : '.$ext'}"', () {
        expect(
          importError(
            scratch('zero/empty${ext.isEmpty ? '' : '.$ext'}', const []),
          ),
          isImportError(ImportErrorKind.empty),
        );
      });
    }
  });

  group('truncated file, for every format', () {
    for (final MapEntry(key: format, value: rel) in onePerFormat.entries) {
      if (format == BookFormat.txt) {
        continue; // below: a cut text file is still text
      }
      for (final frac in const [0.1, 0.5, 0.9]) {
        test('$rel cut to ${(frac * 100).round()}%', () {
          final b = fixtureBytes(rel);
          final cut = Uint8List.sublistView(b, 0, (b.length * frac).round());
          // PDF, MOBI, PDB, ZIP and FB2 all carry the evidence: %%EOF, the
          // record table, the central directory, the closing tag.
          _expectFailsCleanly(cut, 'cut/${rel.split('/').last}.$frac', {
            ImportErrorKind.truncated,
            ImportErrorKind.corrupt,
          });
        });
      }
    }
    test('every 1/64 cut of each format fails cleanly or imports', () {
      for (final rel in onePerFormat.values) {
        final b = fixtureBytes(rel);
        for (var k = 1; k < 64; k++) {
          _survives(
            Uint8List.sublistView(b, 0, b.length * k ~/ 64),
            'cut64/${rel.split('/').last}',
          );
        }
      }
    });
    test(
      'txt/pride-utf8.txt cut inside a multi-byte character still imports',
      () {
        final b = utf8.encode('Chapter 1\n\nCafé crème — fin');
        final r = imp(scratch('cut/text.txt', b.sublist(0, b.length - 2)));
        final s = expectValidEpub(r.readablePath);
        expect(s.docs.values.join(), contains('Café crème'));
      },
    );
    test('UTF-16LE text cut to an odd length still imports', () {
      final b = fixtureBytes('txt/pride-utf16le-bom.txt');
      final r = imp(scratch('cut/utf16.txt', b.sublist(0, b.length - 1)));
      expect(r.metadata.title, 'utf16');
    });
  });

  group('corrupt file, for every format', () {
    test('EPUB: a damaged entry fails its CRC', () {
      final b = Uint8List.fromList(fixtureBytes('epub/alice.epub'));
      for (var i = 0; i < 8; i++) {
        b[b.length * 2 ~/ 5 + i] ^= 0x5A;
      }
      _expectFailsCleanly(b, 'bad/alice.epub', {ImportErrorKind.corrupt});
    });
    test('EPUB: container.xml names a missing package document', () {
      final bytes = zipBytes(
        {
          'mimetype': 'application/epub+zip'.codeUnits,
          'META-INF/container.xml':
              '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
                      '<rootfile full-path="OEBPS/missing.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'
                  .codeUnits,
        },
        stored: {'mimetype'},
      );
      _expectFailsCleanly(bytes, 'bad/noopf.epub', {ImportErrorKind.corrupt});
    });
    test('PDF: body without objects or xref', () {
      final b = utf8.encode('%PDF-1.4\n${'garbage ' * 200}\n%%EOF\n');
      _expectFailsCleanly(Uint8List.fromList(b), 'bad/garbage.pdf', {
        ImportErrorKind.corrupt,
      });
    });
    for (final rel in [
      'mobi7/alice.mobi',
      'kf8/alice.azw3',
      'palmdoc/pride-lz77.pdb',
    ]) {
      test('$rel: a PalmDOC back-reference before the start of the text', () {
        final b = Uint8List.fromList(fixtureBytes(rel));
        final r1 = _rec(b, 1);
        b[r1] = 0x80; // back-reference, distance 0x1F...
        b[r1 + 1] = 0xF8; // ...with no output to refer back to
        _expectFailsCleanly(b, 'bad/${rel.split('/').last}', {
          ImportErrorKind.corrupt,
        });
      });
    }
    test('PDB: record offsets out of order', () {
      final b = Uint8List.fromList(fixtureBytes('palmdoc/pride-none.pdb'));
      b.setRange(78 + 2 * 8, 78 + 2 * 8 + 4, [0, 0, 0, 100]);
      _expectFailsCleanly(b, 'bad/order.pdb', {ImportErrorKind.corrupt});
    });
    test('FB2: mismatched tags', () {
      final s = utf8
          .decode(fixtureBytes('fb2/pride.fb2'))
          .replaceFirst('</section>', '</sectoin>');
      _expectFailsCleanly(Uint8List.fromList(utf8.encode(s)), 'bad/pride.fb2', {
        ImportErrorKind.corrupt,
      });
    });
    test('FB2: bad base64 in the cover binary drops the cover with a warning', () {
      final s = utf8.decode(fixtureBytes('fb2/pride.fb2'));
      final at = s.indexOf('<binary id="cover.png"');
      final bad =
          '${s.substring(0, at)}<binary id="cover.png" content-type="image/png">!!!not base64!!!</binary>'
          '${s.substring(s.indexOf('</binary>', at) + 9)}';
      final r = imp(scratch('bad/cover.fb2', utf8.encode(bad)));
      expect(r.metadata.cover, isNull);
      expect(r.warnings, isNotEmpty);
      expectValidEpub(r.readablePath);
    });
    test('FB2.ZIP: the deflated .fb2 fails its CRC', () {
      final b = Uint8List.fromList(fixtureBytes('fb2zip/pride.fb2.zip'));
      b[b.length ~/ 2] ^= 0xFF;
      _expectFailsCleanly(b, 'bad/pride.fb2.zip', {ImportErrorKind.corrupt});
    });
    test('FB2.ZIP: a .fb2 entry that is not FictionBook', () {
      final b = zipBytes({
        'book.fb2': utf8.encode(
          '<?xml version="1.0"?><html><body>no</body></html>',
        ),
      });
      _expectFailsCleanly(b, 'bad/notfb2.fb2.zip', {ImportErrorKind.corrupt});
    });
    test('TXT: binary data named .txt is not text', () {
      final b = Uint8List.fromList(
        List.generate(4096, (i) => (i * 37) % 7 == 0 ? 0 : (i * 13) & 0xFF),
      );
      _expectFailsCleanly(b, 'bad/binary.txt', {ImportErrorKind.unknownFormat});
    });
    test('CBZ: the cover page is not an image', () {
      final b = zipBytes({
        '001.png': utf8.encode('this is not a picture'),
        '002.png': const [1],
      });
      _expectFailsCleanly(b, 'bad/comic.cbz', {ImportErrorKind.corrupt});
    });
    test('CBZ: a damaged page fails its CRC', () {
      final good = zipBytes({
        '001.png': fixtureBytes('fb2/pride.fb2').sublist(0, 600),
        '002.png': List.filled(300, 7),
      });
      final b = Uint8List.fromList(good);
      b[60] ^= 0xFF;
      _expectFailsCleanly(b, 'bad/crc.cbz', {ImportErrorKind.corrupt});
    });
  });

  group('seeded byte mutations never escape as anything but ImportException', () {
    // ARCANA_FUZZ_ROUNDS=10 runs ten times as many (a one-off deep pass).
    final scale =
        int.tryParse(Platform.environment['ARCANA_FUZZ_ROUNDS'] ?? '') ?? 1;
    for (final MapEntry(key: format, value: rel) in onePerFormat.entries) {
      final rounds =
          scale *
          (format == BookFormat.mobi7 ||
                  format == BookFormat.kf8 ||
                  format == BookFormat.epub
              ? 40
              : 120);
      test(
        '$rel x $rounds',
        timeout: Timeout(Duration(minutes: 2 * scale)),
        () {
          final b = fixtureBytes(rel);
          for (var seed = 0; seed < rounds; seed++) {
            // half the rounds spare the first 1 KB, so detection still succeeds
            // and the damage reaches the format's parser
            _survives(
              mutate(
                b,
                seed,
                n: 1 + seed % 16,
                from: seed.isEven ? 0 : (b.length > 2048 ? 1024 : 0),
              ),
              'fuzz/${rel.split('/').last}',
            );
          }
        },
      );
    }
  });
}
