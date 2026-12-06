import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';
import '../file_source.dart';
import 'codecs.dart';

class EncodingGuess {
  final TextCodec codec;
  final double confidence; // 0..1, heuristic
  final String why;
  const EncodingGuess(this.codec, this.confidence, this.why);
  @override
  String toString() => '${codec.name} (${confidence.toStringAsFixed(2)}; $why)';
}

/// The first 128 KB plus 64 KB from the middle, so a long ASCII preamble
/// (Gutenberg front matter) does not starve the sample of non-ASCII bytes.
///
/// Both windows are cut at a byte below 0x40, which is neither a lead nor a
/// trail byte in UTF-8, Shift_JIS, EUC-JP, GBK or EUC-KR, so the joint never
/// splits a character (a split one would fail strict UTF-8 and send a UTF-8
/// book to the legacy codecs).
Uint8List encodingSample(FileSource src) {
  if (src.length <= 192 * 1024) return src.readUpTo(0, src.length);
  var head = src.readUpTo(0, 128 * 1024);
  final cut = _lastSafe(head);
  if (cut < 0) return Uint8List.sublistView(head, 0, completeUtf8Length(head));
  head = Uint8List.sublistView(head, 0, cut + 1);
  final mid = src.readUpTo(src.length ~/ 2, 64 * 1024);
  final start = _firstSafe(mid), end = _lastSafe(mid);
  if (start < 0 || end <= start) return head;
  return (BytesBuilder(copy: false)
        ..add(head)
        ..add(Uint8List.sublistView(mid, start + 1, end + 1)))
      .takeBytes();
}

const _safeWindow = 4096;

int _lastSafe(Uint8List b) {
  for (var i = b.length - 1; i >= 0 && i >= b.length - _safeWindow; i--) {
    if (b[i] < 0x40) return i;
  }
  return -1;
}

int _firstSafe(Uint8List b) {
  for (var i = 0; i < b.length && i < _safeWindow; i++) {
    if (b[i] < 0x40) return i;
  }
  return -1;
}

/// BOM → UTF-16 NUL pattern → ASCII → strict UTF-8 → score the legacy
/// candidates on decode errors and script plausibility. When nothing scores,
/// the answer is windows-1252, the Latin-1 fallback.
EncodingGuess detectEncoding(Uint8List sample) {
  final b = sample;
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    return EncodingGuess(utf8Codec, 1, 'UTF-8 BOM');
  }
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    return EncodingGuess(utf16le, 1, 'UTF-16LE BOM');
  }
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    return EncodingGuess(utf16be, 1, 'UTF-16BE BOM');
  }

  final utf16 = utf16ByNulPattern(b);
  if (utf16 != null) {
    return EncodingGuess(
      utf16,
      0.9,
      'UTF-16 without BOM (NUL in every other byte)',
    );
  }

  var high = 0;
  for (final c in b) {
    if (c >= 0x80) high++;
  }
  if (high == 0) return EncodingGuess(utf8Codec, 1, 'pure ASCII');
  try {
    utf8.decode(Uint8List.sublistView(b, 0, completeUtf8Length(b)));
    return EncodingGuess(utf8Codec, 1, 'strict UTF-8 decode succeeded');
  } on FormatException {
    // fall through to the legacy encodings
  }

  final scored = <(TextCodec, double, String)>[];
  for (final c in _candidates) {
    final (score, why) = _score(c.decodeAll(b));
    scored.add((c, score, why));
  }
  scored.sort((x, y) => y.$2.compareTo(x.$2));
  final best = scored.first, second = scored[1];
  if (best.$2 <= 0.05) {
    if (looksLikeBig5(b)) {
      throw const ImportException(
        ImportErrorKind.unsupportedFormat,
        'the text looks Big5-encoded (Traditional Chinese), which cannot be decoded yet; save it as UTF-8 and import it again',
        detected: 'txt-big5',
      );
    }
    return EncodingGuess(
      windows1252,
      0.3,
      'no candidate scored (best ${best.$1.name} ${best.$2.toStringAsFixed(2)}); Latin-1 fallback',
    );
  }
  final margin = (best.$2 - second.$2).clamp(0, 1).toDouble();
  return EncodingGuess(
    best.$1,
    (0.5 + margin).clamp(0, 1).toDouble(),
    '${best.$3}; runner-up ${second.$1.name} ${second.$2.toStringAsFixed(2)}',
  );
}

/// Mostly high bytes, nearly all in well-formed Big5 pairs (lead 0x81-0xFE,
/// trail 0x40-0x7E or 0xA1-0xFE). Asked only after every codec we have
/// failed to explain the text, since GB2312 bytes are well-formed Big5 too.
bool looksLikeBig5(Uint8List b) {
  var pairs = 0, bad = 0, high = 0;
  for (var i = 0; i < b.length; i++) {
    final c = b[i];
    if (c < 0x80) continue;
    high++;
    if (c >= 0x81 && c <= 0xFE && i + 1 < b.length) {
      final t = b[i + 1];
      if ((t >= 0x40 && t <= 0x7E) || (t >= 0xA1 && t <= 0xFE)) {
        pairs++;
        high++;
        i++;
        continue;
      }
    }
    bad++;
  }
  return high > b.length * 0.3 && pairs > 64 && bad <= pairs * 0.01;
}

/// UTF-16 without a BOM: one byte of each pair is mostly zero.
TextCodec? utf16ByNulPattern(Uint8List b) {
  var evenZero = 0, oddZero = 0;
  final n = b.length < 4096 ? b.length : 4096;
  if (n < 8) return null;
  for (var i = 0; i + 1 < n; i += 2) {
    if (b[i] == 0) evenZero++;
    if (b[i + 1] == 0) oddZero++;
  }
  if (oddZero > n / 4 && evenZero < n / 40) return utf16le;
  if (evenZero > n / 4 && oddZero < n / 40) return utf16be;
  return null;
}

final List<TextCodec> _candidates = [
  windows1252,
  windows1250,
  windows1251,
  koi8r,
  shiftJis,
  eucJp,
  gbk,
  eucKr,
];

const _commonHan =
    '的一是不了人我在有他這这中大來来上國国個个到說说們们為为子和你地出道也時时年得就那要下以生會会自著着去之過过家學学'
    '對对可她裡里後后小麼么心多天而能好都然沒没日於于起還还發发成事只作當当想看文無无開开手十用主行方又如前所本見见經经'
    '頭头面公同三已老從从動动兩两長长知民樣样現现分將将外但身些與与高意進进把法此實实回二理美點点月明其種种聲声全工己話话'
    '兒儿者向情部正名定女問问力機机給给等幾几很業业最間间新什打便位因重被走電电四第門门相次東东王行者曰云';
final _commonHanSet = _commonHan.runes.toSet();
final _cyrTop = 'оеаинтсрвл'.runes.toSet();
final _latinWord = RegExp(r'[A-Za-zÀ-ɏ]+');

/// (score, reason). About 1 for natural text in that encoding, negative for
/// text full of replacement and C1 control characters.
(double, String) _score(String s) {
  var fffd = 0, c1 = 0, hira = 0, kata = 0, han = 0, hanCommon = 0, hangul = 0;
  var cyr = 0, cyrLower = 0, cyrTop = 0, latinExt = 0, symbols = 0, other = 0;
  for (final r in s.runes) {
    if (r < 0x80) continue;
    if (r == 0xFFFD) {
      fffd++;
    } else if (r < 0xA0) {
      c1++;
    } else if (r >= 0x3040 && r <= 0x309F) {
      hira++;
    } else if (r >= 0x30A0 && r <= 0x30FF) {
      kata++;
    } else if (r >= 0x4E00 && r <= 0x9FFF) {
      han++;
      if (_commonHanSet.contains(r)) hanCommon++;
    } else if (r >= 0xAC00 && r <= 0xD7AF) {
      hangul++;
    } else if (r >= 0x0400 && r <= 0x04FF) {
      cyr++;
      if (r >= 0x0430 && r <= 0x045F) cyrLower++;
      if (_cyrTop.contains(r)) cyrTop++;
    } else if (r >= 0xC0 && r <= 0x24F && r != 0xD7 && r != 0xF7) {
      latinExt++;
    } else if ((r >= 0x3000 && r <= 0x303F) ||
        (r >= 0xFF00 && r <= 0xFFEF) ||
        (r >= 0x2000 && r <= 0x206F)) {
      symbols++; // CJK, fullwidth and general punctuation: neutral-positive
    } else {
      other++;
    }
  }
  final total =
      fffd + c1 + hira + kata + han + hangul + cyr + latinExt + symbols + other;
  if (total == 0) return (0, 'nothing decoded');
  final errRate = (fffd + c1) / total;
  final cjk = hira + kata + han + hangul;
  double plaus;
  String why;
  if (cjk >= cyr && cjk >= latinExt) {
    final jp = (hira + kata) / (cjk == 0 ? 1 : cjk);
    final common = han == 0 ? 0.0 : hanCommon / han;
    // Japanese prose is about 40-60% kana; Chinese prose has many very common Han.
    final textLike = jp > 0.25 ? 1.0 : (common * 3).clamp(0, 1).toDouble();
    final korean = hangul / (cjk == 0 ? 1 : cjk);
    plaus = (korean > 0.5 ? 1.0 : textLike) * ((cjk + symbols) / total);
    why =
        'CJK ${(cjk / total * 100).round()}%, kana ${(jp * 100).round()}%, common-Han ${(common * 100).round()}%';
  } else if (cyr >= latinExt) {
    final lower = cyrLower / cyr, top = cyrTop / cyr;
    // Russian prose is ~90% lower case and ~50% its ten commonest letters;
    // far below either is other bytes read as Cyrillic.
    plaus = lower < 0.7 || top < 0.3
        ? 0
        : (lower > 0.75 ? 1.0 : lower) *
              (top / 0.55).clamp(0, 1) *
              (cyr / total);
    why =
        'Cyrillic ${(cyr / total * 100).round()}%, lower ${(lower * 100).round()}%, top-letters ${(top * 100).round()}%';
  } else {
    // Latin: accented letters should be a minority inside words.
    var withExt = 0, sane = 0;
    for (final w in _latinWord.allMatches(s)) {
      final t = w.group(0)!;
      var ext = 0;
      for (final r in t.runes) {
        if (r >= 0xC0) ext++;
      }
      if (ext == 0) continue;
      withExt++;
      if (ext * 2 <= t.length && t.length > 1) sane++;
    }
    final sanity = withExt == 0 ? 0.0 : sane / withExt;
    // Under half the accented words plausible: CJK bytes read as Latin.
    plaus = sanity < 0.5 ? 0 : sanity * (latinExt / total);
    why =
        'Latin-ext ${(latinExt / total * 100).round()}%, sane words ${(sanity * 100).round()}%';
  }
  return (
    plaus - errRate * 2,
    '$why, errors ${(errRate * 100).toStringAsFixed(1)}%',
  );
}
