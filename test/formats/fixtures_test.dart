// AC5: each committed fixture is public domain, under 300 KB, and has its
// source in test/fixtures/README.md, one table row per file; none carries the
// Project Gutenberg name.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcana_ebook_reader/formats/formats.dart';
import 'package:arcana_ebook_reader/formats/src/file_source.dart';
import 'package:arcana_ebook_reader/formats/src/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

const _maxBytes = 300000;
final _gutenberg = RegExp('gutenberg', caseSensitive: false);

/// The files in test/fixtures that are not fixtures.
const _notFixtures = {'make_fixtures.dart', 'README.md', '.gitattributes'};

final _root = Directory('test${sep}fixtures');

/// Fixture path relative to test/fixtures, with '/' separators.
List<String> _fixturePaths() {
  final prefix = '${_root.path}$sep';
  final paths = [
    for (final f in _root.listSync(recursive: true).whereType<File>())
      f.path.substring(prefix.length).replaceAll(sep, '/'),
  ]..sort();
  return [
    for (final p in paths)
      if (!_notFixtures.contains(p)) p,
  ];
}

/// [b] as UTF-16 text, starting at byte [from] (0 or 1, so a file that is not
/// UTF-16 at all is still read at both alignments).
String _utf16(Uint8List b, {required bool little, required int from}) {
  final units = <int>[];
  for (var i = from; i + 1 < b.length; i += 2) {
    units.add(little ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1]);
  }
  return String.fromCharCodes(units);
}

/// Where [b] names Project Gutenberg, read as Latin-1, UTF-16LE or UTF-16BE.
List<String> _gutenbergHits(Uint8List b) => [
  if (_gutenberg.hasMatch(latin1.decode(b))) 'latin1',
  for (final from in const [0, 1]) ...[
    if (_gutenberg.hasMatch(_utf16(b, little: true, from: from)))
      'utf-16le@$from',
    if (_gutenberg.hasMatch(_utf16(b, little: false, from: from)))
      'utf-16be@$from',
  ],
];

/// Every entry (name and bytes) of the ZIP at [path], or null when it is not one.
Map<String, Uint8List>? _zipEntries(String path) {
  final fs = FileSource.open(File(path));
  try {
    final head = fs.readUpTo(0, 4);
    if (head.length < 4 || head[0] != 0x50 || head[1] != 0x4B) return null;
    final zip = ZipReader.open(fs);
    return {
      for (final e in zip.entries)
        if (!e.isDirectory)
          e.name: Uint8List.fromList(zip.read(e, maxBytes: 64 << 20)),
    };
  } finally {
    fs.close();
  }
}

void main() {
  final paths = _fixturePaths();

  // `| `path` | …` rows of the README's table, keyed by first cell.
  final readme = File('${_root.path}${sep}README.md').readAsLinesSync();
  final rows = <String, int>{};
  for (final line in readme) {
    final m = RegExp(r'^\|\s*`([^`]+)`\s*\|').firstMatch(line);
    if (m != null) rows.update(m.group(1)!, (n) => n + 1, ifAbsent: () => 1);
  }

  test('there are fixtures, and the README lists them', () {
    expect(paths.length, greaterThanOrEqualTo(27));
    expect(rows, isNotEmpty);
  });

  group('every fixture is under 300 KB', () {
    for (final rel in paths) {
      test(
        rel,
        () => expect(
          File('${_root.path}$sep${rel.replaceAll('/', sep)}').lengthSync(),
          lessThan(_maxBytes),
        ),
      );
    }
  });

  group('README.md has exactly one table row per fixture', () {
    for (final rel in paths) {
      test(
        rel,
        () => expect(
          rows[rel],
          1,
          reason: 'README.md needs one row whose first cell is `$rel`',
        ),
      );
    }
    test('every row names a file that exists', () {
      for (final rel in rows.keys) {
        expect(
          paths,
          contains(rel),
          reason: 'README.md lists `$rel`, which is not a fixture',
        );
      }
    });
  });

  group('no fixture names Project Gutenberg', () {
    for (final rel in paths) {
      test(rel, () {
        final path = '${_root.path}$sep${rel.replaceAll('/', sep)}';
        final bytes = File(path).readAsBytesSync();
        expect(_gutenbergHits(bytes), isEmpty, reason: '$rel (raw bytes)');
        final entries = _zipEntries(path);
        if (entries != null) {
          for (final MapEntry(key: name, value: data) in entries.entries) {
            expect(
              _gutenberg.hasMatch(name),
              isFalse,
              reason: '$rel: entry name $name',
            );
            expect(_gutenbergHits(data), isEmpty, reason: '$rel: entry $name');
          }
        }
      });
    }
  });

  group('no converted book names Project Gutenberg either', () {
    // This reaches the text inside the PalmDOC-compressed MOBI, KF8 and PDB
    // records, which the raw bytes above cannot show.
    for (final rel in paths) {
      if (rel.contains('big5')) continue;
      test(rel, () {
        final r = prepareImportSync(
          File('${_root.path}$sep${rel.replaceAll('/', sep)}'),
          outDir: outDir('fixtures'),
        );
        if (!r.converted) return; // read in place: the checks above covered it
        final entries = _zipEntries(r.readablePath);
        expect(entries, isNotNull, reason: '${r.readablePath} is not a ZIP');
        expect(entries, isNotEmpty);
        for (final MapEntry(key: name, value: data) in entries!.entries) {
          expect(_gutenberg.hasMatch(name), isFalse, reason: '$rel -> $name');
          expect(
            _gutenbergHits(data),
            isEmpty,
            reason: '$rel -> converted entry $name',
          );
        }
      });
    }
  });
}
