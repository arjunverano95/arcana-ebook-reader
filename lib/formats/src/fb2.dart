import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart'
    show XmlDefaultEntityMapping, XmlException, XmlTagException;
import 'package:xml/xml_events.dart';

import 'epub_writer.dart';
import 'errors.dart';
import 'images.dart';
import 'model.dart';
import 'text/codecs.dart';
import 'text/detect_encoding.dart';
import 'xhtml.dart';

const maxFb2Bytes = 512 << 20;
const _maxBinaryBase64 = 48 << 20;

const _css = '''
body { margin: 0 3%; }
h1, h2, h3, h4, h5, h6 { text-align: center; margin: 1.2em 0 0.8em; }
p { margin: 0; text-indent: 1.5em; }
p.empty, p.subtitle, p.text-author, p.date, p.title, p.v { text-indent: 0; }
p.subtitle { text-align: center; font-weight: bold; margin: 1em 0; }
p.title { font-weight: bold; margin: 0.8em 0 0.4em; }
p.text-author { text-align: right; font-style: italic; }
blockquote.epigraph { margin: 1em 0 1em 30%; font-style: italic; }
blockquote.cite { margin: 1em 5%; }
div.poem { margin: 1em 10%; }
div.stanza { margin: 0.8em 0; }
div.image { text-align: center; margin: 1em 0; }
div.image img { max-width: 100%; }
''';

/// The text codec for an FB2 byte stream: BOM, UTF-16 NUL pattern, the XML
/// declaration's encoding, else UTF-8 (the XML default). A declaration that
/// names an encoding this library lacks, or a UTF-8 claim the bytes break,
/// falls back to detection with a warning.
TextCodec fb2Codec(Uint8List head, List<String> warnings) {
  if (head.length >= 3 &&
      head[0] == 0xEF &&
      head[1] == 0xBB &&
      head[2] == 0xBF) {
    return utf8Codec;
  }
  if (head.length >= 2 && head[0] == 0xFF && head[1] == 0xFE) return utf16le;
  if (head.length >= 2 && head[0] == 0xFE && head[1] == 0xFF) return utf16be;
  final u16 = utf16ByNulPattern(head);
  if (u16 != null) return u16;
  final prolog = latin1.decode(
    head.length > 1024 ? Uint8List.sublistView(head, 0, 1024) : head,
  );
  final m = RegExp(r'''^\s*<\?xml[^>]*\bencoding\s*=\s*["']([^"']+)["']''')
      .firstMatch(prolog);
  final guess = detectEncoding(head);
  if (m == null) {
    if (guess.codec != utf8Codec) {
      warnings.add(
        'FB2 has no encoding declaration and is not UTF-8; decoded as ${guess.codec.name}',
      );
    }
    return guess.codec == utf8Codec ? utf8Codec : guess.codec;
  }
  final declared = codecForLabel(m.group(1)!);
  if (declared == null) {
    warnings.add(
      'FB2 declares encoding "${m.group(1)}", which is not supported; decoded as ${guess.codec.name}',
    );
    return guess.codec;
  }
  if (declared == utf8Codec && guess.codec != utf8Codec) {
    warnings.add('FB2 says UTF-8 but is not; decoded as ${guess.codec.name}');
    return guess.codec;
  }
  return declared;
}

class _EventSink implements Sink<List<XmlEvent>> {
  final void Function(List<XmlEvent>) f;
  _EventSink(this.f);
  @override
  void add(List<XmlEvent> data) => f(data);
  @override
  void close() {}
}

/// FB2 (FictionBook 2) → EPUB 3 into [w], from a byte stream. XML is parsed
/// as a stream of events, so the document is never a DOM in memory; images
/// (the bulk of an FB2) are decoded and written one at a time as their
/// `<binary>` closes. The rendered text is held until the end, so links
/// and image references can be resolved wherever their targets turn up.
({BookMetadata meta, List<NavPoint> toc}) fb2ToEpub(
  Iterable<Uint8List> chunks,
  EpubWriter w, {
  required String fallbackTitle,
  required List<String> warnings,
}) {
  final it = chunks.iterator;
  final first = <Uint8List>[];
  var n = 0;
  while (n < 64 * 1024 && it.moveNext()) {
    first.add(it.current);
    n += it.current.length;
  }
  final hb = BytesBuilder();
  first.forEach(hb.add);
  final head = hb.takeBytes();
  if (head.isEmpty) {
    throw const ImportException(
      ImportErrorKind.empty,
      'the FictionBook document is empty',
      detected: 'fb2',
    );
  }
  final codec = fb2Codec(head, warnings);

  final c = _Fb2(w, warnings);
  w.addStylesheet('style.css', _css);
  var events = 0;
  final input =
      XmlEventDecoder(
        entityMapping: const XmlDefaultEntityMapping.html5(), // &nbsp; and friends appear in real FB2
        validateNesting: true,
        validateDocument: true,
      ).startChunkedConversion(
        _EventSink((list) {
          events += list.length;
          list.forEach(c.event);
        }),
      );

  var pending = '';
  var sinceEvents = 0;
  void feed(String s) {
    if (s.isEmpty) return;
    pending = pending.isEmpty ? s : pending + s;
    // Cut before the last '<' so every piece ends between markup and no
    // entity is split; a text run with no '<' (a big <binary>) goes in 1 MB
    // pieces, cut before an unfinished '&'.
    var cut = pending.lastIndexOf('<');
    if (cut <= 0) {
      if (pending.length < (1 << 20)) return;
      cut = pending.length;
      final amp = pending.lastIndexOf('&');
      if (amp >= 0 && !pending.substring(amp).contains(';')) cut = amp;
      if (cut == 0) return;
    }
    final before = events;
    input.add(pending.substring(0, cut));
    sinceEvents = events == before ? sinceEvents + cut : 0;
    if (sinceEvents > (8 << 20)) {
      corrupt(
        'FB2 stops parsing as XML (8 MB without a complete element)',
        detected: 'fb2',
      );
    }
    pending = pending.substring(cut);
  }

  try {
    final dec = codec.decoder();
    var total = 0;
    for (final b in first) {
      total += b.length;
      feed(dec.add(b));
    }
    while (it.moveNext()) {
      total += it.current.length;
      if (total > maxFb2Bytes) {
        tooLarge('FictionBook is over ${maxFb2Bytes >> 20} MB');
      }
      feed(dec.add(it.current));
    }
    feed(dec.close());
  } on XmlException catch (e) {
    corrupt('FB2 is not well-formed XML: ${e.message}', detected: 'fb2');
  }
  try {
    if (pending.isNotEmpty) input.add(pending);
    input.close();
  } on XmlTagException catch (e) {
    truncated(
      'FB2 ends before its closing tags (${e.message})',
      detected: 'fb2',
    );
  } on XmlException catch (e) {
    corrupt(
      'FB2 is not well-formed XML at its end: ${e.message}',
      detected: 'fb2',
    );
  }
  return c.finish(fallbackTitle);
}

class _Doc {
  final String file;
  String? title;
  final html = StringBuffer();
  _Doc(this.file);
}

const _inlineParents = {
  'p',
  'v',
  'subtitle',
  'text-author',
  'td',
  'th',
  'a',
  'strong',
  'emphasis',
  'style',
  'strikethrough',
  'sub',
  'sup',
  'code',
  'date',
};

const _simple = <String, (String, String)>{
  'subtitle': ('<p class="subtitle"', '</p>'),
  'v': ('<p class="v"', '</p>'),
  'text-author': ('<p class="text-author"', '</p>'),
  'date': ('<p class="date"', '</p>'),
  'epigraph': ('<blockquote class="epigraph"', '</blockquote>'),
  'cite': ('<blockquote class="cite"', '</blockquote>'),
  'annotation': ('<div class="annotation"', '</div>'),
  'poem': ('<div class="poem"', '</div>'),
  'stanza': ('<div class="stanza"', '</div>'),
  'strong': ('<strong', '</strong>'),
  'emphasis': ('<em', '</em>'),
  'strikethrough': ('<s', '</s>'),
  'sub': ('<sub', '</sub>'),
  'sup': ('<sup', '</sup>'),
  'code': ('<code', '</code>'),
  'style': ('<span', '</span>'),
  'table': ('<table', '</table>'),
  'tr': ('<tr', '</tr>'),
};

final _digits = RegExp(r'^\d+$');
final _placeholder = RegExp('([IL])(\\d+)');

class _Fb2 {
  final EpubWriter w;
  final List<String> warnings;
  _Fb2(this.w, this.warnings);

  // Metadata from <description>.
  String? title, lang, publisher, coverId;
  final authors = <String>[];
  String? annotation;
  Map<String, String>? _author;
  StringBuffer? _capture;
  String? _captureField;
  int _captureDepth = 0;
  Uint8List? coverBytes;
  String? coverMime;

  // Structure.
  final _stack = <String>[];
  final _close = <String>[];
  int _skip = 0;
  final _docs = <_Doc>[];
  _Doc? _doc;
  int _bodyNo = 0, _notesNo = 0, _sectionDepth = 0, _genId = 0;
  String? _bodyName;
  bool _bodyHasToc = false;
  final _sectionIds = <String>[];
  StringBuffer? _title;
  int _titleP = 0;
  bool _titleInSection = false;
  final toc = <NavPoint>[];
  final _idFile = <String, String>{};
  final _usedIds = <String>{};
  final _refs = <(String, String)>[];

  // <binary> in progress.
  String? _binId;
  StringBuffer? _bin;
  int _binNo = 0;
  final _binHref = <String, String>{};

  static String? _attr(XmlStartElementEvent e, String local) {
    for (final a in e.attributes) {
      if (a.localName == local) return a.value;
    }
    return null;
  }

  void event(XmlEvent e) {
    if (e is XmlStartElementEvent) {
      _start(e);
      if (e.isSelfClosing) _end();
    } else if (e is XmlEndElementEvent) {
      _end();
    } else if (e is XmlTextEvent) {
      _text(e.value);
    } else if (e is XmlCDATAEvent) {
      _text(e.value);
    }
  }

  void _write(String s) => _doc?.html.write(s);

  void _text(String raw) {
    if (_skip > 0 || _stack.isEmpty) return;
    if (_bin != null) {
      if (_bin!.length + raw.length > _maxBinaryBase64) {
        warnings.add(
          'image "$_binId" is over ${_maxBinaryBase64 >> 20} MB of base64; skipped',
        );
        _bin = null;
      } else {
        _bin!.write(raw);
      }
      return;
    }
    if (_capture != null) {
      _capture!.write(raw);
      return;
    }
    if (_doc == null) return;
    final t = raw.replaceAll(RegExp('[]'), '');
    _title?.write(t);
    _write(esc(t, attr: false));
  }

  void _start(XmlStartElementEvent e) {
    final name = e.localName;
    if (_skip > 0) {
      _skip++;
      _stack.add(name);
      return;
    }
    if (_stack.isEmpty) {
      if (name != 'FictionBook') {
        corrupt(
          'the root element is <$name>, not <FictionBook>',
          detected: 'fb2',
        );
      }
      _stack.add(name);
      return;
    }
    if (_stack.length == 1) {
      switch (name) {
        case 'description':
          break;
        case 'body':
          _startBody(e);
        case 'binary':
          _binId = _attr(e, 'id');
          _bin = StringBuffer();
        default:
          _skip = 1; // <stylesheet> and anything unknown
      }
      _stack.add(name);
      return;
    }
    if (_stack[1] == 'description') {
      _descStart(name, e);
    } else if (_stack[1] == 'body') {
      _bodyStart(name, e);
    } else {
      _skip = 1;
    }
    _stack.add(name);
  }

  void _end() {
    final name = _stack.removeLast();
    if (_skip > 0) {
      _skip--;
      return;
    }
    if (_stack.isEmpty) return;
    if (_stack.length == 1) {
      if (name == 'body') _endBody();
      if (name == 'binary') _endBinary();
      return;
    }
    if (_stack[1] == 'description') {
      _descEnd(name);
    } else if (_stack[1] == 'body') {
      _bodyEnd(name);
    }
  }

  // ------------------------------------------------------- description

  void _descStart(String name, XmlStartElementEvent e) {
    if (_capture != null) {
      if (name == 'p') _capture!.write('\n');
      return;
    }
    final path = [..._stack.skip(1), name].join('/');
    switch (path) {
      case 'description/title-info/book-title':
        _beginCapture('title');
      case 'description/title-info/author':
        _author = {};
      case 'description/title-info/author/first-name' ||
          'description/title-info/author/middle-name' ||
          'description/title-info/author/last-name' ||
          'description/title-info/author/nickname':
        _beginCapture(name);
      case 'description/title-info/lang':
        _beginCapture('lang');
      case 'description/title-info/annotation':
        _beginCapture('annotation');
      case 'description/publish-info/publisher':
        _beginCapture('publisher');
      case 'description/title-info/coverpage/image':
        final href = _attr(e, 'href');
        if (href != null && href.startsWith('#') && coverId == null) {
          coverId = href.substring(1);
        }
    }
  }

  void _beginCapture(String field) {
    _capture = StringBuffer();
    _captureField = field;
    _captureDepth = _stack.length + 1;
  }

  void _descEnd(String name) {
    if (_capture != null && _stack.length + 1 == _captureDepth) {
      final v = _capture
          .toString()
          .replaceAll(RegExp(r'[ \t\r\f]+'), ' ')
          .trim();
      _capture = null;
      switch (_captureField) {
        case 'title':
          if (v.isNotEmpty) title ??= v;
        case 'lang':
          if (v.isNotEmpty) lang ??= v;
        case 'publisher':
          if (v.isNotEmpty) publisher ??= v;
        case 'annotation':
          if (v.isNotEmpty) {
            annotation ??= v.replaceAll(RegExp(r'\s*\n\s*'), '\n');
          }
        default:
          if (v.isNotEmpty) _author?[_captureField!] = v;
      }
      return;
    }
    if (name == 'author' && _author != null && _stack.last == 'title-info') {
      final a = _author!;
      final full = [
        a['first-name'],
        a['middle-name'],
        a['last-name'],
      ].whereType<String>().join(' ').trim();
      final shown = full.isNotEmpty ? full : (a['nickname'] ?? '');
      if (shown.isNotEmpty) authors.add(shown);
      _author = null;
    }
  }

  // -------------------------------------------------------------- body

  void _newDoc(String file) {
    if (_doc != null &&
        _doc!.html.toString().trim().isEmpty &&
        _doc!.file.startsWith('fb') &&
        file.startsWith('fb')) {
      return;
    }
    _doc = _Doc(file);
    _docs.add(_doc!);
  }

  String _mainFile() =>
      'fb${_docs.where((d) => d.file.startsWith('fb')).length.toString().padLeft(4, '0')}.xhtml';

  void _startBody(XmlStartElementEvent e) {
    _bodyNo++;
    _sectionDepth = 0;
    _bodyHasToc = false;
    final name = _attr(e, 'name');
    _bodyName = _bodyNo == 1 ? null : name;
    if (_bodyName == null) {
      _newDoc(_mainFile());
    } else {
      _notesNo++;
      _doc = _Doc(_notesNo == 1 ? 'notes.xhtml' : 'notes$_notesNo.xhtml');
      _docs.add(_doc!);
    }
    _close.add('');
  }

  void _endBody() {
    _close.removeLast();
    if (_bodyName != null && !_bodyHasToc) {
      final label = _bodyName!.isEmpty
          ? 'Notes'
          : _bodyName![0].toUpperCase() + _bodyName!.substring(1);
      toc.add(NavPoint(label, _doc!.file));
      _doc!.title ??= label;
    }
  }

  String _idAttr(String? id) {
    if (id == null || id.isEmpty) return '';
    _idFile.putIfAbsent(id, () => _doc!.file);
    final safe = safeXmlId(id);
    return _usedIds.add(safe) ? ' id="$safe"' : '';
  }

  void _open(String open, String close, String? id) {
    _write('$open${_idAttr(id)}>');
    _close.add(close);
  }

  /// Children only; an id still gets an anchor so links land.
  void _transparent(String? id) {
    final a = _idAttr(id);
    if (a.isNotEmpty) _write('<span$a></span>');
    _close.add('');
  }

  int _ref(String id, [String alt = '']) {
    _refs.add((id, alt));
    return _refs.length - 1;
  }

  void _bodyStart(String name, XmlStartElementEvent e) {
    final id = _attr(e, 'id');
    final parent = _stack.last;
    switch (name) {
      case 'section':
        _sectionDepth++;
        if (_sectionDepth == 1 && _bodyName == null) _newDoc(_mainFile());
        var sid = id;
        if (sid == null || sid.isEmpty || _usedIds.contains(safeXmlId(sid))) {
          sid = 'arcana-s${_genId++}';
        }
        if (id != null && id.isNotEmpty) {
          _idFile.putIfAbsent(id, () => _doc!.file);
        }
        _sectionIds.add(sid);
        _open('<section', '</section>', sid);
      case 'title':
        _titleP = 0;
        if (parent == 'section' || parent == 'body') {
          final level = _sectionDepth == 0
              ? 1
              : (_sectionDepth > 6 ? 6 : _sectionDepth);
          _title = StringBuffer();
          _titleInSection = parent == 'section';
          _open('<h$level', '</h$level>', id);
        } else {
          _open('<p class="title"', '</p>', id);
        }
      case 'p':
        if (parent == 'title') {
          if (_titleP++ > 0) {
            _write('<br/>');
            _title?.write(' ');
          }
          _transparent(id);
        } else {
          _open('<p', '</p>', id);
        }
      case 'empty-line':
        _write('<p class="empty">&#160;</p>');
        _close.add('');
      case 'image':
        final href = _attr(e, 'href');
        if (href != null && href.startsWith('#') && href.length > 1) {
          final ph = 'I${_ref(href.substring(1), _attr(e, 'alt') ?? '')}';
          _write(
            _inlineParents.contains(parent)
                ? ph
                : '<div class="image"${_idAttr(id)}>$ph</div>',
          );
        }
        _close.add('');
      case 'a':
        final href = _attr(e, 'href');
        var h = '';
        if (href != null && href.startsWith('#') && href.length > 1) {
          h = 'L${_ref(href.substring(1))}';
        } else if (href != null &&
            RegExp(r'^(https?|mailto):', caseSensitive: false).hasMatch(href)) {
          h = ' href="${esc(href)}"';
        }
        final note = _attr(e, 'type') == 'note' ? ' epub:type="noteref"' : '';
        _write('<a$h$note${_idAttr(id)}>');
        _close.add('</a>');
      case 'td' || 'th':
        final attrs = StringBuffer();
        for (final k in const ['colspan', 'rowspan']) {
          final v = _attr(e, k);
          if (v != null && _digits.hasMatch(v)) attrs.write(' $k="$v"');
        }
        final align = _attr(e, 'align');
        if (align != null &&
            const {'left', 'right', 'center'}.contains(align)) {
          attrs.write(' style="text-align: $align"');
        }
        _open('<$name$attrs', '</$name>', id);
      default:
        final s = _simple[name];
        if (s != null) {
          _open(s.$1, s.$2, id);
        } else {
          _transparent(id);
        }
    }
  }

  void _bodyEnd(String name) {
    _write(_close.removeLast());
    if (name == 'section') {
      _sectionDepth--;
      _sectionIds.removeLast();
    } else if (name == 'title' && _title != null) {
      final label = _title.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      _title = null;
      if (label.isEmpty) return;
      _doc!.title ??= label;
      if (_bodyName == null) {
        if (_titleInSection && _sectionIds.isNotEmpty) {
          toc.add(
            NavPoint(
              label,
              '${_doc!.file}#${safeXmlId(_sectionIds.last)}',
              _sectionDepth - 1,
            ),
          );
        }
      } else if (!_titleInSection && !_bodyHasToc) {
        toc.add(NavPoint(label, _doc!.file));
        _bodyHasToc = true;
      }
    }
  }

  // ----------------------------------------------------------- binary

  void _endBinary() {
    final id = _binId, b64 = _bin;
    _binId = null;
    _bin = null;
    if (id == null || b64 == null) return;
    Uint8List bytes;
    try {
      bytes = base64.decode(b64.toString().replaceAll(RegExp(r'\s'), ''));
    } on FormatException {
      warnings.add('image "$id" is not valid base64; skipped');
      return;
    }
    final t = sniffImage(bytes);
    if (t == null) {
      warnings.add('binary "$id" is not an image this reader shows; skipped');
      return;
    }
    final href = 'images/b${(_binNo++).toString().padLeft(4, '0')}.${t.ext}';
    final cover = id == coverId && coverBytes == null;
    w.addImage(href, bytes, cover: cover);
    _binHref.putIfAbsent(id, () => href);
    if (cover) {
      coverBytes = bytes;
      coverMime = t.mime;
    }
  }

  // ----------------------------------------------------------- finish

  String _resolve(String html) => html.replaceAllMapped(_placeholder, (m) {
    final (id, alt) = _refs[int.parse(m.group(2)!)];
    if (m.group(1) == 'I') {
      final h = _binHref[id];
      return h == null ? '' : '<img src="$h" alt="${esc(alt)}"/>';
    }
    final f = _idFile[id];
    return f == null ? '' : ' href="$f#${safeXmlId(id)}"';
  });

  ({BookMetadata meta, List<NavPoint> toc}) finish(String fallbackTitle) {
    final bookTitle = title ?? fallbackTitle;
    final language = cleanLanguage(lang);
    final written = <String>{};
    for (final d in _docs) {
      final body = d.html.toString();
      if (body.trim().isEmpty) continue;
      w.addDocument(
        d.file,
        xhtmlPage(
          d.title ?? bookTitle,
          _resolve(body),
          lang: language ?? 'und',
          css: const ['style.css'],
        ),
      );
      written.add(d.file);
    }
    if (written.isEmpty) {
      corrupt('FictionBook has no <body> content', detected: 'fb2');
    }
    for (final (id, _) in _refs) {
      if (!_binHref.containsKey(id) && !_idFile.containsKey(id)) {
        warnings.add('reference to "#$id" has no target; dropped');
        break; // one warning is enough
      }
    }
    return (
      meta: BookMetadata(
        title: bookTitle,
        authors: authors,
        language: language,
        publisher: publisher,
        description: annotation,
        cover: coverBytes,
        coverMediaType: coverMime,
      ),
      toc: [
        for (final p in toc)
          if (written.contains(p.href.split('#').first)) p,
      ],
    );
  }
}
