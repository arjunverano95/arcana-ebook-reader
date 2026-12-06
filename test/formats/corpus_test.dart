// Every public-domain book in the katara corpus (outside the repository,
// never committed). It runs only when ARCANA_CORPUS names the corpus folder,
// so `flutter test` is self-contained:
//
//   $env:ARCANA_CORPUS = 'C:\Projects\MINE\arcana_test_corpus\katara'
//   fvm flutter test test/formats/corpus_test.dart
//
// The corpus is only read. Converted books go under the system temp folder.
import 'dart:io';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

final corpusRoot = Platform.environment['ARCANA_CORPUS'];

/// Expected outcome per corpus folder: a format, or an error kind.
const _expect = <String, Object>{
  'epub': BookFormat.epub,
  'kf8': BookFormat.kf8,
  'mobi7': BookFormat.mobi7,
  'txt': BookFormat.txt,
  'fb2': BookFormat.fb2,
  'html': ImportErrorKind.unsupportedFormat,
};

const _perFile = <String, Object>{
  'derived/pg23962-big5.txt': ImportErrorKind.unsupportedFormat,
  'derived/pushkin-metel-cp1251.fb2': BookFormat.fb2,
  'fb2zip/alice-calibre.fb2.zip': BookFormat.fb2Zip,
  'fb2zip/alice-calibre.fb2': BookFormat.fb2,
  'unseal_fixtures/alice-old.mobi': BookFormat.mobi7,
  'unseal_fixtures/alice-kf8.azw3': BookFormat.kf8,
  'unseal_fixtures/alice-joint.mobi': BookFormat.kf8,
  'unseal_pg/alice-old-pg.mobi': BookFormat.mobi7,
  'unseal_pg/alice-kf8-pg.azw3': BookFormat.kf8,
  'unseal_pg/palmdoc-none.mobi': BookFormat.mobi7,
  // a fuzz file whose PalmDOC stream refers back before its start (E2: throw)
  'unseal_pg/palmdoc-compressed.mobi': ImportErrorKind.corrupt,
};

void main() {
  final corpus = corpusRoot;
  if (corpus == null || corpus.isEmpty) {
    test(
      'corpus',
      () {},
      skip: 'ARCANA_CORPUS is not set; set it to the katara corpus folder to run the corpus tests',
    );
    return;
  }
  final root = Directory(corpus);
  if (!root.existsSync()) {
    test('corpus', () => fail('ARCANA_CORPUS=$corpus is not a folder'));
    return;
  }
  final files =
      root
          .listSync(recursive: true)
          .whereType<File>()
          .where(
            (f) =>
                !f.path.contains('${sep}libmobi$sep') &&
                !f.path.endsWith('.md'),
          )
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in files) {
    final rel = f.path.substring(root.path.length + 1).replaceAll(sep, '/');
    final want =
        _perFile[rel] ??
        _expect[rel.split('/').first] ??
        (rel.startsWith('derived/') ? BookFormat.txt : null);
    test('$rel -> ${want is Enum ? want.name : '?'}', () async {
      expect(want, isNotNull, reason: 'add $rel to the expectations');
      if (want is ImportErrorKind) {
        final e = importError(f, out: 'corpus');
        expect(e.kind, want);
        expectAnticipated(e);
        return;
      }
      final r = imp(f, out: 'corpus');
      expect(r.format, want);
      expect(r.metadata.title.trim(), isNotEmpty);
      if (r.converted) {
        // AC2: a valid EPUB (every manifest item present, no kindle: URI),
        // detected as an EPUB, and the same bytes when converted twice.
        expectValidEpub(r.readablePath);
        expect(
          (await detectFormat(File(r.readablePath))).format,
          BookFormat.epub,
        );
        final again = imp(f, out: 'corpus-again');
        expect(
          File(again.readablePath).readAsBytesSync(),
          File(r.readablePath).readAsBytesSync(),
        );
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
