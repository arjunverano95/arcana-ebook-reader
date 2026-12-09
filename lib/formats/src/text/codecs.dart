import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart' as cs;

/// Incremental text decoder: feed byte chunks, get text for every complete
/// character; [close] flushes what is left. Lets TXT and FB2 stream.
abstract class TextDecoder {
  String add(Uint8List chunk);
  String close();
}

abstract class TextCodec {
  /// The WHATWG-style label, e.g. `utf-8`, `windows-1251`.
  String get name;
  TextDecoder decoder();

  /// True when [decoder] really streams; false for codecs that buffer the
  /// whole input (the CJK multi-byte ones from `charset`).
  bool get streams => true;

  String decodeAll(Uint8List b) {
    final d = decoder();
    return d.add(b) + d.close();
  }
}

// ------------------------------------------------------------------ UTF-8

class _Utf8Codec extends TextCodec {
  @override
  String get name => 'utf-8';
  @override
  TextDecoder decoder() => _Utf8Decoder();
}

class _Utf8Decoder implements TextDecoder {
  Uint8List _carry = Uint8List(0);
  bool _start = true;

  @override
  String add(Uint8List chunk) {
    var b = _carry.isEmpty
        ? chunk
        : (BytesBuilder(copy: false)
                ..add(_carry)
                ..add(chunk))
              .takeBytes();
    if (_start && b.length >= 3) {
      _start = false;
      if (b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
        b = Uint8List.sublistView(b, 3);
      }
    }
    final end = completeUtf8Length(b);
    _carry = Uint8List.fromList(Uint8List.sublistView(b, end));
    return utf8.decode(Uint8List.sublistView(b, 0, end), allowMalformed: true);
  }

  @override
  String close() {
    final rest = _carry;
    _carry = Uint8List(0);
    if (_start &&
        rest.length >= 3 &&
        rest[0] == 0xEF &&
        rest[1] == 0xBB &&
        rest[2] == 0xBF) {
      return utf8.decode(Uint8List.sublistView(rest, 3), allowMalformed: true);
    }
    return utf8.decode(rest, allowMalformed: true);
  }
}

/// Length of [b] without an incomplete UTF-8 sequence at its end.
int completeUtf8Length(List<int> b) {
  var end = b.length;
  for (var k = 1; k <= 3 && end - k >= 0; k++) {
    final c = b[end - k];
    if (c & 0xC0 == 0x80) continue; // continuation byte
    if (c >= 0xC0) {
      final need = c >= 0xF0
          ? 4
          : c >= 0xE0
          ? 3
          : 2;
      if (k < need) end -= k;
    }
    break;
  }
  return end;
}

// ----------------------------------------------------------------- UTF-16

class _Utf16Codec extends TextCodec {
  final bool le;
  _Utf16Codec(this.le);
  @override
  String get name => le ? 'utf-16le' : 'utf-16be';
  @override
  TextDecoder decoder() => _Utf16Decoder(le);
}

class _Utf16Decoder implements TextDecoder {
  final bool le;
  int _odd = -1;
  int _highSurrogate = -1;
  bool _start = true;
  _Utf16Decoder(this.le);

  @override
  String add(Uint8List chunk) {
    final units = <int>[];
    if (_highSurrogate >= 0) {
      units.add(_highSurrogate);
      _highSurrogate = -1;
    }
    var i = 0;
    if (_odd >= 0 && chunk.isNotEmpty) {
      final a = _odd, b = chunk[0];
      units.add(le ? a | (b << 8) : (a << 8) | b);
      _odd = -1;
      i = 1;
    }
    for (; i + 1 < chunk.length; i += 2) {
      final a = chunk[i], b = chunk[i + 1];
      units.add(le ? a | (b << 8) : (a << 8) | b);
    }
    if (i < chunk.length) _odd = chunk[i];
    if (_start && units.isNotEmpty) {
      _start = false;
      if (units[0] == 0xFEFF) units.removeAt(0);
    }
    if (units.isNotEmpty && units.last >= 0xD800 && units.last <= 0xDBFF) {
      _highSurrogate = units.removeLast();
    }
    return String.fromCharCodes(units);
  }

  @override
  String close() {
    final out = _highSurrogate >= 0 ? '�' : '';
    _highSurrogate = -1;
    return _odd >= 0 ? '$out�' : out;
  }
}

// ------------------------------------------------------------ single-byte

class SingleByteCodec extends TextCodec {
  @override
  final String name;
  final Uint16List _upper; // code points for bytes 0x80..0xFF

  SingleByteCodec(this.name, this._upper);

  @override
  TextDecoder decoder() => _SingleByteDecoder(_upper);
}

class _SingleByteDecoder implements TextDecoder {
  final Uint16List upper;
  _SingleByteDecoder(this.upper);

  @override
  String add(Uint8List chunk) {
    final out = Uint16List(chunk.length);
    for (var i = 0; i < chunk.length; i++) {
      final c = chunk[i];
      out[i] = c < 0x80 ? c : upper[c - 0x80];
    }
    return String.fromCharCodes(out);
  }

  @override
  String close() => '';
}

/// The upper half of a `charset` code page. Bytes the page leaves undefined
/// (0x81, 0x8D, 0x8F, 0x90, 0x9D in windows-1252) decode to the C1 control
/// of the same value, as the WHATWG Encoding Standard does; the detector
/// counts those as errors, so a wrong guess still loses.
Uint16List _fromCharset(cs.CodePage page) {
  final s = page.decode(
    List<int>.generate(128, (i) => i + 0x80),
    allowInvalid: true,
  );
  return Uint16List.fromList([
    for (var i = 0; i < 128; i++)
      s.codeUnitAt(i) == 0xFFFD ? 0x80 + i : s.codeUnitAt(i),
  ]);
}

/// KOI8-R upper half, from unicode.org MAPPINGS/VENDORS/MISC/KOI8-R.TXT.
/// (`charset` has no KOI8-R.)
final Uint16List _koi8rUpper = Uint16List.fromList(const [
  0x2500,
  0x2502,
  0x250C,
  0x2510,
  0x2514,
  0x2518,
  0x251C,
  0x2524,
  0x252C,
  0x2534,
  0x253C,
  0x2580,
  0x2584,
  0x2588,
  0x258C,
  0x2590, //
  0x2591,
  0x2592,
  0x2593,
  0x2320,
  0x25A0,
  0x2219,
  0x221A,
  0x2248,
  0x2264,
  0x2265,
  0x00A0,
  0x2321,
  0x00B0,
  0x00B2,
  0x00B7,
  0x00F7, //
  0x2550,
  0x2551,
  0x2552,
  0x0451,
  0x2553,
  0x2554,
  0x2555,
  0x2556,
  0x2557,
  0x2558,
  0x2559,
  0x255A,
  0x255B,
  0x255C,
  0x255D,
  0x255E, //
  0x255F,
  0x2560,
  0x2561,
  0x0401,
  0x2562,
  0x2563,
  0x2564,
  0x2565,
  0x2566,
  0x2567,
  0x2568,
  0x2569,
  0x256A,
  0x256B,
  0x256C,
  0x00A9, //
  0x044E,
  0x0430,
  0x0431,
  0x0446,
  0x0434,
  0x0435,
  0x0444,
  0x0433,
  0x0445,
  0x0438,
  0x0439,
  0x043A,
  0x043B,
  0x043C,
  0x043D,
  0x043E, //
  0x043F,
  0x044F,
  0x0440,
  0x0441,
  0x0442,
  0x0443,
  0x0436,
  0x0432,
  0x044C,
  0x044B,
  0x0437,
  0x0448,
  0x044D,
  0x0449,
  0x0447,
  0x044A, //
  0x042E,
  0x0410,
  0x0411,
  0x0426,
  0x0414,
  0x0415,
  0x0424,
  0x0413,
  0x0425,
  0x0418,
  0x0419,
  0x041A,
  0x041B,
  0x041C,
  0x041D,
  0x041E, //
  0x041F,
  0x042F,
  0x0420,
  0x0421,
  0x0422,
  0x0423,
  0x0416,
  0x0412,
  0x042C,
  0x042B,
  0x0417,
  0x0428,
  0x042D,
  0x0429,
  0x0427,
  0x042A,
]);

// ----------------------------------------------------- CJK (whole input)

class _WholeCodec extends TextCodec {
  @override
  final String name;
  final String Function(List<int>) _decode;
  _WholeCodec(this.name, this._decode);

  @override
  bool get streams => false;

  @override
  TextDecoder decoder() => _WholeDecoder(_decode);
}

class _WholeDecoder implements TextDecoder {
  final String Function(List<int>) _decode;
  final _buf = BytesBuilder(copy: false);
  _WholeDecoder(this._decode);
  @override
  String add(Uint8List chunk) {
    _buf.add(chunk);
    return '';
  }

  @override
  String close() {
    final b = _buf.takeBytes();
    try {
      return _decode(b);
    } catch (_) {
      // charset's decoders throw on some malformed input even when lenient
      return latin1.decode(b);
    }
  }
}

// ------------------------------------------------------------- registry

final TextCodec utf8Codec = _Utf8Codec();
final TextCodec utf16le = _Utf16Codec(true);
final TextCodec utf16be = _Utf16Codec(false);

/// WHATWG decodes "latin1"/"iso-8859-1"/"us-ascii" as windows-1252, its
/// superset; this does the same, so the Latin-1 fallback is this codec.
final TextCodec windows1252 = SingleByteCodec(
  'windows-1252',
  _fromCharset(cs.windows1252),
);
final TextCodec windows1250 = SingleByteCodec(
  'windows-1250',
  _fromCharset(cs.windows1250),
);
final TextCodec windows1251 = SingleByteCodec(
  'windows-1251',
  _fromCharset(cs.windows1251),
);
final TextCodec koi8r = SingleByteCodec('koi8-r', _koi8rUpper);
final TextCodec shiftJis = _WholeCodec(
  'shift_jis',
  (b) => const cs.ShiftJISCodec(allowMalformed: true).decode(b),
);
final TextCodec eucJp = _WholeCodec(
  'euc-jp',
  (b) => const cs.EucJPCodec(true).decode(b),
);
final TextCodec gbk = _WholeCodec(
  'gbk',
  (b) => const cs.GbkCodec(allowMalformed: true).decode(b),
);
final TextCodec eucKr = _WholeCodec(
  'euc-kr',
  (b) => const cs.EucKRCodec(true).decode(b),
);

/// The codec for an encoding label (an XML prolog, a MOBI code page name),
/// or null when we have none. Big5 is deliberately absent: its only
/// pure-Dart table is MPL-licensed (enough_convert).
TextCodec? codecForLabel(String label) {
  final l = label.toLowerCase().replaceAll(RegExp(r'[\s_-]'), '');
  return switch (l) {
    'utf8' || 'unicode11utf8' => utf8Codec,
    'utf16' || 'utf16le' || 'unicode' => utf16le,
    'utf16be' => utf16be,
    'windows1252' ||
    'cp1252' ||
    'iso88591' ||
    'latin1' ||
    'l1' ||
    'usascii' ||
    'ascii' => windows1252,
    'windows1250' || 'cp1250' => windows1250,
    'windows1251' || 'cp1251' || 'win1251' => windows1251,
    'koi8r' || 'koi8' => koi8r,
    'shiftjis' || 'sjis' || 'cp932' || 'windows31j' || 'mskanji' => shiftJis,
    'eucjp' => eucJp,
    'gbk' || 'gb2312' || 'cp936' || 'gb18030' || 'euccn' => gbk,
    'euckr' || 'cp949' || 'ksc56011987' => eucKr,
    _ => null,
  };
}

/// MOBI header code page → codec (65001 UTF-8, 1252 by default).
TextCodec codecForCodePage(int cp) => switch (cp) {
  65001 => utf8Codec,
  1250 => windows1250,
  1251 => windows1251,
  _ => windows1252,
};
