import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;

/// PDF fixtures generated in code, so no book or downloaded PDF is ever
/// committed. Every generator is deterministic: no dates, no random.
///
/// Every byte is latin1, so a StringBuffer's length is the byte offset the
/// xref table needs. Binary values are written as `<...>` hex strings.

/// Builds a PDF from [objects] (object `n` is `objects[n - 1]`, written as the
/// text between `n 0 obj` and `endobj`). Object 1 must be the catalog.
/// [trailerExtra] is appended inside the trailer dictionary.
Uint8List _buildPdf(List<String> objects, {String trailerExtra = ''}) {
  final b = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(b.length);
    b.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xrefAt = b.length;
  b.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    b.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  b.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R$trailerExtra >>\nstartxref\n$xrefAt\n%%EOF\n',
  );
  return Uint8List.fromList(latin1.encode(b.toString()));
}

/// A content stream object; /Length is the exact content byte count.
String _stream(String content) =>
    '<< /Length ${content.length} >>\nstream\n$content\nendstream';

const _blueRect = '0 0 1 rg 20 20 160 260 re f';

/// Page objects for [count] pages, two objects per page (page, then content),
/// starting at object [firstObj]. Page `k` (1-based) is object `firstObj + 2 * (k - 1)`.
List<String> _pageObjects(int count, {required int firstObj}) {
  final objs = <String>[];
  for (var k = 0; k < count; k++) {
    final content = firstObj + 2 * k + 1;
    objs.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Contents $content 0 R >>',
    );
    objs.add(_stream(_blueRect));
  }
  return objs;
}

String _kids(int count, {required int firstObj}) =>
    [for (var k = 0; k < count; k++) '${firstObj + 2 * k} 0 R'].join(' ');

/// [pages] pages, each 200x300 (2:3) with a blue rectangle, so page 1 renders non-white. No outline.
Uint8List plainPdf({int pages = 1}) => _buildPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [${_kids(pages, firstObj: 3)}] /Count $pages >>',
  ..._pageObjects(pages, firstObj: 3),
]);

/// 5 pages with this outline (title -> 1-based page):
///   Chapter One -> 1, Chapter Two -> 3 (child Part A -> 4), Chapter Three -> 5.
Uint8List outlinedPdf() {
  const pages = 5;
  // Objects: 1 catalog, 2 pages, 3..12 page+content pairs, 13 outline root, 14..17 items.
  const root = 13, one = 14, two = 15, partA = 16, three = 17;
  String page(int k) => '${3 + 2 * (k - 1)} 0 R';
  return _buildPdf([
    '<< /Type /Catalog /Pages 2 0 R /Outlines $root 0 R >>',
    '<< /Type /Pages /Kids [${_kids(pages, firstObj: 3)}] /Count $pages >>',
    ..._pageObjects(pages, firstObj: 3),
    '<< /Type /Outlines /First $one 0 R /Last $three 0 R /Count 4 >>',
    '<< /Title (Chapter One) /Parent $root 0 R /Next $two 0 R /Dest [${page(1)} /XYZ null null null] >>',
    '<< /Title (Chapter Two) /Parent $root 0 R /Prev $one 0 R /Next $three 0 R /First $partA 0 R /Last $partA 0 R '
        '/Count 1 /Dest [${page(3)} /XYZ null null null] >>',
    '<< /Title (Part A) /Parent $two 0 R /Dest [${page(4)} /XYZ null null null] >>',
    '<< /Title (Chapter Three) /Parent $root 0 R /Prev $two 0 R /Dest [${page(5)} /XYZ null null null] >>',
  ]);
}

/// User password "" and owner password "owner": it opens with an empty password.
Uint8List ownerPasswordOnlyPdf() =>
    _encryptedPdf(userPassword: '', ownerPassword: 'owner');

/// User password "secret" and owner password "owner": it needs a password to open.
Uint8List userPasswordPdf() =>
    _encryptedPdf(userPassword: 'secret', ownerPassword: 'owner');

/// A `%PDF-1.4` header and filler: no objects, no xref, nothing PDFium can repair into a document.
Uint8List brokenPdf() {
  final b = StringBuffer('%PDF-1.4\n');
  for (var i = 0; i < 12; i++) {
    b.write(
      'this is filler text and not a pdf object, line $i, padded out to some length.\n',
    );
  }
  return Uint8List.fromList(latin1.encode(b.toString()));
}

Future<File> writePdf(Directory dir, String name, Uint8List bytes) async {
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

// --- Standard Security Handler, revision 2 (RC4, 40-bit), PDF 1.7 Algorithms 3.2 to 3.4 ---

const _pad = <int>[
  0x28,
  0xBF,
  0x4E,
  0x5E,
  0x4E,
  0x75,
  0x8A,
  0x41,
  0x64,
  0x00,
  0x4E,
  0x56,
  0xFF,
  0xFA,
  0x01,
  0x08, //
  0x2E,
  0x2E,
  0x00,
  0xB6,
  0xD0,
  0x68,
  0x3E,
  0x80,
  0x2F,
  0x0C,
  0xA9,
  0xFE,
  0x64,
  0x53,
  0x69,
  0x7A,
];

/// P = -4 as an unsigned 32-bit little-endian value.
const _pLittleEndian = <int>[0xFC, 0xFF, 0xFF, 0xFF];

List<int> _padded(String password) =>
    [...latin1.encode(password), ..._pad].sublist(0, 32);

List<int> _rc4(List<int> key, List<int> data) {
  final s = List<int>.generate(256, (i) => i);
  var j = 0;
  for (var i = 0; i < 256; i++) {
    j = (j + s[i] + key[i % key.length]) & 0xFF;
    final t = s[i];
    s[i] = s[j];
    s[j] = t;
  }
  final out = Uint8List(data.length);
  var a = 0, c = 0;
  for (var n = 0; n < data.length; n++) {
    a = (a + 1) & 0xFF;
    c = (c + s[a]) & 0xFF;
    final t = s[a];
    s[a] = s[c];
    s[c] = t;
    out[n] = data[n] ^ s[(s[a] + s[c]) & 0xFF];
  }
  return out;
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// One page, no content stream, and no strings outside the trailer /ID and the
/// /Encrypt dictionary, so no object needs encrypting (Algorithm 3.1 is not needed).
Uint8List _encryptedPdf({
  required String userPassword,
  required String ownerPassword,
}) {
  final paddedUser = _padded(userPassword);
  // Algorithm 3.3 (R2): O = RC4(first 5 bytes of MD5(pad(owner)), pad(user)).
  final o = _rc4(
    md5.convert(_padded(ownerPassword)).bytes.sublist(0, 5),
    paddedUser,
  );
  final id0 = md5.convert(ascii.encode('arcana-pdf-fixture-id')).bytes;
  // Algorithm 3.2 (R2): K = first 5 bytes of MD5(pad(user) ++ O ++ P ++ ID0).
  final k = md5
      .convert([...paddedUser, ...o, ..._pLittleEndian, ...id0])
      .bytes
      .sublist(0, 5);
  // Algorithm 3.4 (R2): U = RC4(K, PAD).
  final u = _rc4(k, _pad);
  return _buildPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] >>',
    '<< /Filter /Standard /V 1 /R 2 /Length 40 /O <${_hex(o)}> /U <${_hex(u)}> /P -4 >>',
  ], trailerExtra: ' /Encrypt 4 0 R /ID [<${_hex(id0)}> <${_hex(id0)}>]');
}
