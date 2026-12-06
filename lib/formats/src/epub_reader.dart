import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'errors.dart';
import 'images.dart';
import 'model.dart';
import 'text/codecs.dart';
import 'xhtml.dart';
import 'zip_reader.dart';

const _maxXml = 16 << 20;
const maxCoverBytes = 32 << 20;

/// [href] (percent-encoded, maybe with a fragment) resolved against the
/// directory [base] (empty, or ending in '/'), with `.` and `..` folded.
String resolveHref(String base, String href) {
  var h = href.split('#').first.split('?').first;
  try {
    h = Uri.decodeComponent(h);
  } on ArgumentError {
    // keep it as written
  } on FormatException {
    // keep it as written
  }
  final parts = <String>[];
  for (final seg in (h.startsWith('/') ? h : '$base$h').split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(seg);
  }
  return parts.join('/');
}

String decodeXmlBytes(Uint8List b) {
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    return utf16le.decodeAll(Uint8List.sublistView(b, 2));
  }
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    return utf16be.decodeAll(Uint8List.sublistView(b, 2));
  }
  final s = utf8.decode(b, allowMalformed: true);
  return s.startsWith('﻿') ? s.substring(1) : s;
}

XmlDocument parseXmlEntry(
  ZipReader zip,
  ZipEntry e,
  String what,
  String detected,
) {
  final text = decodeXmlBytes(zip.read(e, maxBytes: _maxXml));
  try {
    return XmlDocument.parse(text);
  } on XmlException catch (x) {
    corrupt('$what is not well-formed XML (${x.message})', detected: detected);
  }
}

String? _text(XmlElement? e) {
  final t = e?.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t == null || t.isEmpty ? null : t;
}

/// Checks an EPUB's structure the way a reader will need it (container →
/// OPF → spine documents present) and reads its metadata and cover. Needs no
/// conversion: the reader opens the source file.
BookMetadata inspectEpub(
  ZipReader zip, {
  required String fallbackTitle,
  required List<String> warnings,
}) {
  final container = zip.findIgnoreCase('META-INF/container.xml');
  if (container == null) {
    corrupt('EPUB has no META-INF/container.xml', detected: 'epub');
  }
  final c = parseXmlEntry(zip, container, 'META-INF/container.xml', 'epub');
  final rootfiles = c.findAllElements('rootfile', namespace: '*').toList();
  final rootfile = rootfiles.firstWhere(
    (r) => r.getAttribute('media-type') == 'application/oebps-package+xml',
    orElse: () => rootfiles.isEmpty
        ? corrupt('container.xml names no rootfile', detected: 'epub')
        : rootfiles.first,
  );
  final opfPath = resolveHref('', rootfile.getAttribute('full-path') ?? '');
  final opfEntry = opfPath.isEmpty
      ? null
      : (zip.find(opfPath) ?? zip.findIgnoreCase(opfPath));
  if (opfEntry == null) {
    corrupt('EPUB package document "$opfPath" is missing', detected: 'epub');
  }
  final opf = parseXmlEntry(zip, opfEntry, opfPath, 'epub');
  final pkg = opf.rootElement;
  if (pkg.localName != 'package') {
    corrupt('$opfPath is not an OPF package document', detected: 'epub');
  }
  final base = opfPath.contains('/')
      ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1)
      : '';

  final metadata = pkg.findElements('metadata', namespace: '*').firstOrNull;
  final manifest = pkg.findElements('manifest', namespace: '*').firstOrNull;
  final spine = pkg.findElements('spine', namespace: '*').firstOrNull;
  if (manifest == null || spine == null) {
    corrupt('$opfPath has no manifest or no spine', detected: 'epub');
  }

  final items = <String, ({String path, String type, String props})>{};
  for (final i in manifest.findElements('item', namespace: '*')) {
    final id = i.getAttribute('id'), href = i.getAttribute('href');
    if (id == null || href == null) continue;
    items[id] = (
      path: resolveHref(base, href),
      type: i.getAttribute('media-type') ?? '',
      props: i.getAttribute('properties') ?? '',
    );
  }
  var found = 0, missing = 0;
  for (final r in spine.findElements('itemref', namespace: '*')) {
    final item = items[r.getAttribute('idref')];
    if (item != null &&
        (zip.find(item.path) ?? zip.findIgnoreCase(item.path)) != null) {
      found++;
    } else {
      missing++;
    }
  }
  if (found == 0) {
    corrupt(
      'EPUB spine lists no document that exists in the archive',
      detected: 'epub',
    );
  }
  if (missing > 0) {
    warnings.add('EPUB spine lists $missing missing document(s)');
  }

  String? meta(String name) =>
      _text(metadata?.findElements(name, namespace: '*').firstOrNull);
  final authors = [
    for (final e
        in metadata?.findElements('creator', namespace: '*') ??
            const <XmlElement>[])
      if (_text(e) != null) _text(e)!,
  ];

  // Cover: EPUB 3 cover-image property, EPUB 2 <meta name="cover">, then
  // an image item whose id or href says "cover".
  ({String path, String type, String props})? coverItem;
  for (final i in items.values) {
    if (i.props.split(RegExp(r'\s+')).contains('cover-image')) {
      coverItem = i;
      break;
    }
  }
  if (coverItem == null) {
    final m = metadata
        ?.findElements('meta', namespace: '*')
        .where((m) => m.getAttribute('name') == 'cover')
        .firstOrNull;
    final ref = m?.getAttribute('content');
    if (ref != null) {
      coverItem =
          items[ref] ??
          items.values
              .where((i) => i.path == resolveHref(base, ref))
              .firstOrNull;
    }
  }
  if (coverItem == null) {
    for (final MapEntry(key: id, value: i) in items.entries) {
      if (i.type.startsWith('image/') &&
          (id.toLowerCase().contains('cover') ||
              i.path.toLowerCase().contains('cover'))) {
        coverItem = i;
        break;
      }
    }
  }
  Uint8List? cover;
  String? coverType;
  if (coverItem != null) {
    final e = zip.find(coverItem.path) ?? zip.findIgnoreCase(coverItem.path);
    if (e == null) {
      warnings.add('EPUB cover image ${coverItem.path} is missing');
    } else if (e.size > maxCoverBytes) {
      warnings.add(
        'EPUB cover image is over ${maxCoverBytes >> 20} MB; not extracted',
      );
    } else {
      final bytes = zip.read(e, maxBytes: maxCoverBytes);
      final t = sniffImage(bytes);
      if (t == null) {
        warnings.add(
          'EPUB cover ${coverItem.path} is not an image this reader shows',
        );
      } else {
        cover = bytes;
        coverType = t.mime;
      }
    }
  }
  final desc = meta('description');
  return BookMetadata(
    title: meta('title') ?? fallbackTitle,
    authors: authors,
    language: cleanLanguage(meta('language')),
    publisher: meta('publisher'),
    description: desc == null ? null : plainText(desc),
    cover: cover,
    coverMediaType: coverType,
  );
}
