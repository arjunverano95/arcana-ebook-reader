import 'dart:io';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  group('prepareImport runs on a background isolate', () {
    test('returns the same result as the synchronous call', () async {
      final a = await prepareImport(
        fixture('fb2/pride.fb2'),
        outDir: outDir('iso'),
      );
      final b = imp(fixture('fb2/pride.fb2'), out: 'iso');
      expect(a.sha256, b.sha256);
      expect(a.format, b.format);
      expect(a.metadata.title, b.metadata.title);
      expect(a.metadata.cover, b.metadata.cover);
      expect(a.readablePath, b.readablePath);
    });
    test(
      'errors cross the isolate as ImportException, not RemoteError',
      () async {
        await expectLater(
          prepareImport(
            scratch('iso/empty.epub', const []),
            outDir: outDir('iso'),
          ),
          throwsA(isImportError(ImportErrorKind.empty)),
        );
      },
    );
    test('a missing file is an io error', () async {
      await expectLater(
        prepareImport(
          File('$scratchRoot${sep}does-not-exist.epub'),
          outDir: outDir('iso'),
        ),
        throwsA(isImportError(ImportErrorKind.io)),
      );
      await expectLater(
        detectFormat(File('$scratchRoot${sep}does-not-exist.epub')),
        throwsA(isImportError(ImportErrorKind.io)),
      );
    });
    test('an output folder that cannot be created is an io error', () {
      final blocker = scratch('iso/a-file', const [1]);
      expect(
        () => prepareImportSync(
          fixture('fb2/pride.fb2'),
          outDir: Directory('${blocker.path}${sep}sub'),
        ),
        throwsA(isImportError(ImportErrorKind.io)),
      );
    });
  });

  group('content hash (L7 duplicates)', () {
    test(
      'is the SHA-256 of the source bytes, for every fixture that imports',
      () {
        for (final rel in fixtureFormats.keys.where(
          (r) => !r.contains('big5'),
        )) {
          final r = imp(fixture(rel), out: 'hash');
          expect(
            r.sha256,
            crypto.sha256.convert(fixtureBytes(rel)).toString(),
            reason: rel,
          );
          expect(r.sourceBytes, fixture(rel).lengthSync());
        }
      },
    );
    test('ignores the file name: a renamed copy is the same book', () {
      final a = imp(fixture('mobi7/alice.mobi'), out: 'hash');
      final b = imp(
        scratch('hash/Some Other Name.prc', fixtureBytes('mobi7/alice.mobi')),
        out: 'hash',
      );
      expect(b.sha256, a.sha256);
      expect(
        b.readablePath,
        a.readablePath,
        reason: 'the converted file is keyed by the hash',
      );
    });
    test('one changed byte changes it', () {
      final b = fixtureBytes('txt/pride-utf8.txt')..[100] ^= 1;
      expect(
        imp(scratch('hash/changed.txt', b), out: 'hash').sha256,
        isNot(imp(fixture('txt/pride-utf8.txt'), out: 'hash').sha256),
      );
    });
  });

  test('titleFromFileName strips book extensions only', () {
    expect(titleFromFileName(r'C:\books\Moby_Dick.fb2.zip'), 'Moby Dick');
    expect(
      titleFromFileName('/sdcard/Download/War and Peace.EPUB'),
      'War and Peace',
    );
    expect(titleFromFileName('notes.v2'), 'notes.v2');
    expect(titleFromFileName('.epub'), '.epub');
    expect(titleFromFileName('___.txt'), 'Untitled');
  });

  group('port shape', () {
    final lib = Directory('lib${sep}formats');
    final files = lib
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    test(
      'pure Dart: imports only dart:*, xml, html, charset, crypto, and itself',
      () {
        final directive = RegExp(
          r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
          multiLine: true,
        );
        const allowedPackages = {'xml', 'html', 'charset', 'crypto'};
        const bannedDart = {
          'dart:ui',
          'dart:html',
          'dart:js',
          'dart:js_interop',
          'dart:mirrors',
          'dart:ffi',
        };
        final root = lib.absolute.uri;
        expect(files, isNotEmpty);
        for (final f in files) {
          for (final m in directive.allMatches(f.readAsStringSync())) {
            final u = m.group(1)!;
            if (u.startsWith('dart:')) {
              expect(bannedDart, isNot(contains(u)), reason: '${f.path}: $u');
            } else if (u.startsWith('package:')) {
              expect(
                allowedPackages,
                contains(u.substring(8).split('/').first),
                reason: '${f.path}: $u',
              );
            } else {
              final target = f.absolute.uri.resolve(u);
              expect(
                target.toString(),
                startsWith(root.toString()),
                reason: '${f.path}: $u leaves lib/formats',
              );
            }
          }
        }
      },
    );
    test('AC6: no Flutter and no material_ui anywhere in lib/formats', () {
      for (final f in files) {
        final src = f.readAsStringSync();
        expect(src, isNot(contains('package:flutter')), reason: f.path);
        expect(src, isNot(contains('material_ui')), reason: f.path);
      }
    });
    test('dependencies are pinned to exact versions', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final lock = File('pubspec.lock').readAsStringSync();
      const pins = {
        'xml': '6.6.1',
        'html': '0.15.7',
        'charset': '2.0.1',
        'crypto': '3.0.8',
      };
      for (final MapEntry(key: p, value: version) in pins.entries) {
        final pin = RegExp(
          '^  $p: (\\S+)\\s*\$',
          multiLine: true,
        ).firstMatch(pubspec)?.group(1);
        expect(
          pin,
          version,
          reason: '$p must be pinned exactly in pubspec.yaml',
        );
        expect(
          lock,
          contains(
            RegExp(
              '  $p:\\r?\\n(?:    .*\\r?\\n)*?    version: "${RegExp.escape(version)}"',
            ),
          ),
          reason: '$p lock != pin',
        );
      }
    });
    test('one public entry library', () {
      final api = File('lib${sep}formats${sep}formats.dart').readAsStringSync();
      expect(api, contains('prepareImport'));
      expect(
        api,
        isNot(contains(RegExp(r'^import ', multiLine: true))),
        reason: 'formats.dart only re-exports',
      );
    });
    test('the public surface of formats.dart is exactly this set (DECISION-17, DECISION-19)', () {
      final api = File('lib${sep}formats${sep}formats.dart')
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      final exports = RegExp(r'''export\s+'([^']+)'([^;]*);''')
          .allMatches(api)
          .toList();
      // A bare `export` (no `show`) would hand out every symbol of the file.
      for (final m in exports) {
        expect(
          m.group(2),
          contains(RegExp(r'\bshow\b')),
          reason: 'export of ${m.group(1)} must say what it shows',
        );
      }
      final shown = <String, Set<String>>{
        for (final m in exports)
          m.group(1)!: {
            for (final n
                in m
                    .group(2)!
                    .replaceFirst(RegExp(r'^\s*show\b'), '')
                    .split(','))
              if (n.trim().isNotEmpty) n.trim(),
          },
      };
      expect(shown, {
        'registry.dart': {'convertedPathFor', 'converterVersion'},
        'src/errors.dart': {'ImportErrorKind', 'ImportException'},
        'src/model.dart': {
          'BookFormat',
          'BookMetadata',
          'ImportResult',
          'NavPoint',
          'ReaderKind',
        },
        'src/prepare.dart': {
          'detectFormat',
          'prepareImport',
          'prepareImportSync',
          'titleFromFileName',
        },
      });
      final all = shown.values.expand((s) => s).toSet();
      expect(
        all,
        containsAll([
          'prepareImport',
          'prepareImportSync',
          'detectFormat',
          'titleFromFileName',
          'convertedPathFor',
          'converterVersion',
        ]),
      );
      expect(all, isNot(contains('formatId')));
      expect(all, isNot(contains('formatIdOf')));
      expect(all, isNot(contains('detect')));
      // the registry is internal to prepareImport (DECISION-17): its ids, entries and v1 gate are not public
      for (final internal in const [
        'FormatEntry',
        'FormatHandler',
        'FormatIds',
        'FormatInput',
        'HandlerResult',
        'ensureFormatEnabled',
        'entryForFormat',
        'formatRegistry',
        'isFormatEnabled',
        'v1Formats',
      ]) {
        expect(
          all,
          isNot(contains(internal)),
          reason: '$internal must stay inside lib/formats',
        );
      }
    });
    test(
      'ImportResult carries no registry id and the library has no detect(File)',
      () {
        for (final f in files) {
          final src = f.readAsStringSync();
          expect(src, isNot(contains(RegExp(r'\bformatId\b'))), reason: f.path);
          expect(src, isNot(contains('formatIdOf')), reason: f.path);
          expect(src, isNot(contains(RegExp(r'\bdetect\('))), reason: f.path);
        }
      },
    );
  });
}
