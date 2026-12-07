import 'package:xml/xml.dart';

import 'epub_reader.dart' show maxCoverBytes, parseXmlEntry;
import 'errors.dart';
import 'images.dart';
import 'model.dart';
import 'xhtml.dart';
import 'zip_reader.dart';

final _chunk = RegExp(r'(\d+)|(\D+)');

/// Natural order: "page2" before "page10", case-insensitive, by path.
int naturalCompare(String a, String b) {
  final x = _chunk.allMatches(a.toLowerCase()).toList(),
      y = _chunk.allMatches(b.toLowerCase()).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i], q = y[i];
    if (p.group(1) != null && q.group(1) != null) {
      final d = BigInt.parse(p.group(1)!).compareTo(BigInt.parse(q.group(1)!));
      if (d != 0) return d;
      final l = p
          .group(1)!
          .length
          .compareTo(q.group(1)!.length); // "01" after "1"
      if (l != 0) return l;
    } else {
      final d = p.group(0)!.compareTo(q.group(0)!);
      if (d != 0) return d;
    }
  }
  final d = x.length.compareTo(y.length);
  return d != 0 ? d : a.compareTo(b);
}

bool _junk(String name) {
  final base = name.split('/').last;
  return name.startsWith('__MACOSX/') ||
      name.contains('/__MACOSX/') ||
      base.startsWith('.');
}

/// The page entries of a comic archive, in reading order.
List<ZipEntry> cbzPages(ZipReader zip) =>
    zip.entries
        .where(
          (e) => !e.isDirectory && !_junk(e.name) && looksLikeImageName(e.name),
        )
        .toList()
      ..sort((a, b) => naturalCompare(a.name, b.name));

String? _t(XmlElement root, String name) {
  final v = root
      .findElements(name, namespace: '*')
      .firstOrNull
      ?.innerText
      .trim();
  return v == null || v.isEmpty ? null : v;
}

/// Metadata from ComicInfo.xml (the ComicRack schema) when present; cover =
/// the FrontCover page it names, else the first page in natural order.
BookMetadata inspectCbz(
  ZipReader zip, {
  required String fallbackTitle,
  required List<String> warnings,
}) {
  final pages = cbzPages(zip);
  if (pages.isEmpty) corrupt('comic archive has no pages', detected: 'cbz');
  String? title, summary, publisher, language;
  var authors = <String>[];
  var coverIndex = 0;
  final info = zip.entries
      .where((e) => e.name.split('/').last.toLowerCase() == 'comicinfo.xml')
      .firstOrNull;
  if (info != null) {
    try {
      final root = parseXmlEntry(zip, info, 'ComicInfo.xml', 'cbz').rootElement;
      final series = _t(root, 'Series'), number = _t(root, 'Number');
      title =
          _t(root, 'Title') ??
          (series == null
              ? null
              : number == null
              ? series
              : '$series #$number');
      authors = (_t(root, 'Writer') ?? '')
          .split(RegExp(r'\s*[,;]\s*'))
          .where((s) => s.isNotEmpty)
          .toList();
      summary = _t(root, 'Summary');
      publisher = _t(root, 'Publisher');
      language = _t(root, 'LanguageISO');
      for (final p in root.findAllElements('Page', namespace: '*')) {
        if (p.getAttribute('Type') == 'FrontCover') {
          final i = int.tryParse(p.getAttribute('Image') ?? '');
          if (i != null && i >= 0 && i < pages.length) coverIndex = i;
          break;
        }
      }
    } on ImportException catch (e) {
      warnings.add('ComicInfo.xml unreadable (${e.message}); ignored');
    }
  }
  final coverEntry = pages[coverIndex];
  if (coverEntry.size > maxCoverBytes) {
    tooLarge('comic cover page is over ${maxCoverBytes >> 20} MB');
  }
  final cover = zip.read(coverEntry, maxBytes: maxCoverBytes);
  final t = sniffImage(cover);
  if (t == null) {
    corrupt(
      'comic cover page ${coverEntry.name} is not an image',
      detected: 'cbz',
    );
  }
  return BookMetadata(
    title: title ?? fallbackTitle,
    authors: authors,
    language: cleanLanguage(language),
    publisher: publisher,
    description: summary,
    cover: cover,
    coverMediaType: t.mime,
    pageCount: pages.length,
  );
}
