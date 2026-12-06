import 'dart:typed_data';

import 'epub_writer.dart';
import 'errors.dart';
import 'model.dart';
import 'text/codecs.dart';
import 'text/detect_encoding.dart';
import 'xhtml.dart';

const maxTextBytes = 256 << 20;

/// Codecs that cannot stream hold the whole input; cap them lower.
const maxWholeDecodeBytes = 64 << 20;

/// A heading: "Chapter 12", "BOOK IV.", "Letter 3", "Глава 5", "第十二章".
final _heading = RegExp(
  r'^\s*((chapter|book|part|letter|volume|stave|canto)\s+([0-9]+|[ivxlcdm]+|one|two|three|four|five|six|seven|eight|nine|ten|the\s+\w+)\b.*'
  r'|(prologue|epilogue|preface|introduction|conclusion)\.?'
  r'|глава\s+\S+.*|часть\s+\S+.*'
  r'|第[0-9０-９一二三四五六七八九十百千〇零]+[章回节節卷部話话].*)$',
  caseSensitive: false,
);

final _gutenberg = RegExp(r'^(Title|Author|Language):\s*(.+)$');

enum _Mode {
  /// Blank lines separate paragraphs; wrapped lines are joined.
  block,

  /// Each line is a paragraph.
  line,

  /// A line that starts with whitespace starts a paragraph.
  indent,
}

_Mode _chooseMode(String sample) {
  final lines = sample.split(RegExp(r'\r\n|\r|\n'));
  if (lines.length < 20) return _Mode.block;
  var blank = 0, indented = 0, nonBlank = 0;
  for (final l in lines) {
    if (l.trim().isEmpty) {
      blank++;
    } else {
      nonBlank++;
      final c = l.codeUnitAt(0);
      if (c == 0x20 || c == 0x09 || c == 0x3000 || c == 0xA0) indented++;
    }
  }
  if (blank / lines.length >= 0.02) return _Mode.block;
  return indented >= nonBlank * 0.1 && indented <= nonBlank * 0.9
      ? _Mode.indent
      : _Mode.line;
}

/// Scripts written without spaces between words, so a wrapped line joins
/// with no space: CJK ideographs, kana, fullwidth forms. Hangul uses spaces.
bool _cjk(int c) =>
    (c >= 0x2E80 && c <= 0x9FFF) ||
    (c >= 0xF900 && c <= 0xFAFF) ||
    (c >= 0xFF00 && c <= 0xFFEF) ||
    (c >= 0xD800 && c <= 0xDFFF);

String? _languageForCodec(TextCodec c) => switch (c.name) {
  'shift_jis' || 'euc-jp' => 'ja',
  'gbk' => 'zh',
  'euc-kr' => 'ko',
  _ => null,
};

/// Plain text → EPUB 3 into [w], streaming: [chunks] are decoded as they
/// arrive and each part (about 40,000 characters, or a new chapter) is
/// written as soon as it is full. [sample] (the start and middle of the
/// text) picks the encoding and the paragraph layout. A given [encoding] is
/// used as is: no guess is made and no "guessed" warning is added.
({BookMetadata meta, List<NavPoint> toc}) textToEpub(
  Iterable<Uint8List> chunks,
  Uint8List sample,
  EpubWriter w, {
  required String fallbackTitle,
  required List<String> warnings,
  String? title,
  List<String> authors = const [],
  TextCodec? encoding,
}) {
  final TextCodec codec;
  if (encoding != null) {
    codec = encoding;
  } else {
    final guess = detectEncoding(sample);
    if (guess.confidence < 0.6) {
      warnings.add(
        'text encoding guessed as ${guess.codec.name}: ${guess.why}',
      );
    }
    codec = guess.codec;
  }
  final b = _TextBuilder(
    w,
    _chooseMode(codec.decodeAll(sample)),
    _languageForCodec(codec),
  );
  final dec = codec.decoder();
  var total = 0;
  for (final c in chunks) {
    total += c.length;
    if (total > maxTextBytes) tooLarge('text is over ${maxTextBytes >> 20} MB');
    if (!codec.streams && total > maxWholeDecodeBytes) {
      tooLarge('${codec.name} text is over ${maxWholeDecodeBytes >> 20} MB');
    }
    b.add(dec.add(c));
  }
  b.add(dec.close());
  b.finish();
  final meta = BookMetadata(
    title:
        b.gTitle ??
        (title != null && title.trim().isNotEmpty
            ? title.trim()
            : fallbackTitle),
    authors: b.gAuthor != null ? [b.gAuthor!] : authors,
    language: b.language,
  );
  return (meta: meta, toc: b.toc);
}

class _TextBuilder {
  final EpubWriter w;
  final _Mode mode;
  String? language;
  String? gTitle, gAuthor;
  final toc = <NavPoint>[];

  String _carry = '';
  bool _pendingCr = false;
  bool _prevBlank = true;
  int _lineNo = 0;
  final _para = StringBuffer();
  final _headingLines = <String>[];
  final _part = StringBuffer();
  String? _partTitle;
  int _partNo = 0, _headingNo = 0, _lastChar = 0;
  bool _partHasText = false;

  _TextBuilder(this.w, this.mode, this.language);

  String get _file => 'text${_partNo.toString().padLeft(4, '0')}.xhtml';

  void add(String s) {
    if (s.isEmpty) return;
    var i = 0, start = 0;
    if (_pendingCr && s.codeUnitAt(0) == 0x0A) i = start = 1;
    _pendingCr = false;
    for (; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c == 0x0A || c == 0x0D || c == 0x0C || c == 0x2028 || c == 0x2029) {
        _line(
          _carry.isEmpty
              ? s.substring(start, i)
              : _carry + s.substring(start, i),
        );
        _carry = '';
        if (c == 0x0D) {
          if (i + 1 < s.length) {
            if (s.codeUnitAt(i + 1) == 0x0A) i++;
          } else {
            _pendingCr = true;
          }
        }
        start = i + 1;
      }
    }
    if (start < s.length) _carry += s.substring(start);
    if (_carry.length > 64 * 1024) {
      // A "line" this long is a file with no line breaks: emit what is here
      // as a paragraph, cut at the last space.
      var cut = _carry.lastIndexOf(' ');
      if (cut < _carry.length ~/ 2) cut = _carry.length;
      final head = _carry.substring(0, cut);
      _carry = _carry.substring(cut);
      _flushHeading();
      _flushPara();
      _para.write(head.trim());
      _flushPara();
    }
  }

  void _line(String raw) {
    _lineNo++;
    final t = raw.trim();
    if (_lineNo <= 300) {
      final m = _gutenberg.firstMatch(t);
      if (m != null) {
        final v = m.group(2)!.trim();
        switch (m.group(1)) {
          case 'Title':
            gTitle ??= v;
          case 'Author':
            gAuthor ??= v;
          case 'Language':
            language = cleanLanguage(v) ?? language;
        }
      }
    }
    if (t.isEmpty) {
      _flushHeading();
      _flushPara();
      _prevBlank = true;
      return;
    }
    if (_headingLines.isNotEmpty) {
      if (mode == _Mode.block && _headingLines.length < 3 && t.length <= 80) {
        _headingLines.add(t);
        return;
      }
      _flushHeading();
    }
    if (t.length <= 80 &&
        _heading.hasMatch(t) &&
        (mode != _Mode.block || _prevBlank)) {
      _flushPara();
      _headingLines.add(t);
      if (mode != _Mode.block) _flushHeading();
      _prevBlank = false;
      return;
    }
    switch (mode) {
      case _Mode.block:
        if (_para.isNotEmpty && !(_cjk(_lastChar) && _cjk(t.codeUnitAt(0)))) {
          _para.write(' ');
        }
        _para.write(t);
        _lastChar = t.codeUnitAt(t.length - 1);
      case _Mode.line:
        _flushPara();
        _para.write(t);
        _flushPara();
      case _Mode.indent:
        final c = raw.isEmpty ? 0 : raw.codeUnitAt(0);
        if (c == 0x20 || c == 0x09 || c == 0x3000 || c == 0xA0) _flushPara();
        if (_para.isNotEmpty) _para.write(' ');
        _para.write(t);
    }
    _prevBlank = false;
  }

  void _flushPara() {
    if (_para.isEmpty) return;
    _part.write('<p>${esc(_para.toString(), attr: false)}</p>\n');
    _para.clear();
    _partHasText = true;
    if (_part.length >= 40000) _flushPart();
  }

  void _flushHeading() {
    if (_headingLines.isEmpty) return;
    if (_partHasText) _flushPart();
    final label = _headingLines.join(' ');
    final id = 'h${_headingNo++}';
    _part.write(
      '<h2 id="$id">${_headingLines.map((l) => esc(l, attr: false)).join('<br/>')}</h2>\n',
    );
    _partTitle ??= label;
    toc.add(NavPoint(label, '$_file#$id'));
    _headingLines.clear();
  }

  void _flushPart() {
    if (_part.isEmpty) return;
    w.addDocument(
      _file,
      xhtmlPage(
        _partTitle ?? gTitle ?? 'Part ${_partNo + 1}',
        _part.toString(),
        lang: language ?? 'und',
      ),
    );
    _partNo++;
    _part.clear();
    _partTitle = null;
    _partHasText = false;
  }

  void finish() {
    if (_carry.isNotEmpty) {
      _line(_carry);
      _carry = '';
    }
    _flushHeading();
    _flushPara();
    _flushPart();
    if (_partNo == 0) {
      throw const ImportException(
        ImportErrorKind.empty,
        'the text holds nothing but whitespace',
      );
    }
  }
}
