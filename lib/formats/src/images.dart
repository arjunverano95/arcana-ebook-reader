import 'bin.dart';

/// An image's media type and file extension, sniffed from its first bytes.
/// Only formats Android's WebView renders count; anything else is null.
({String mime, String ext})? sniffImage(List<int> b) {
  if (hasPrefix(b, const [0xFF, 0xD8, 0xFF])) {
    return (mime: 'image/jpeg', ext: 'jpg');
  }
  if (hasPrefix(b, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return (mime: 'image/png', ext: 'png');
  }
  if (hasPrefix(b, 'GIF87a'.codeUnits) || hasPrefix(b, 'GIF89a'.codeUnits)) {
    return (mime: 'image/gif', ext: 'gif');
  }
  if (b.length >= 12 &&
      hasPrefix(b, 'RIFF'.codeUnits) &&
      hasPrefix(b, 'WEBP'.codeUnits, 8)) {
    return (mime: 'image/webp', ext: 'webp');
  }
  if (b.length > 54 && hasPrefix(b, 'BM'.codeUnits)) {
    return (mime: 'image/bmp', ext: 'bmp');
  }
  if (b.length >= 12 &&
      hasPrefix(b, 'ftyp'.codeUnits, 4) &&
      (hasPrefix(b, 'avif'.codeUnits, 8) ||
          hasPrefix(b, 'avis'.codeUnits, 8))) {
    return (mime: 'image/avif', ext: 'avif');
  }
  return null;
}

/// File-name test for container entries (CBZ pages). Content is checked
/// separately, when the entry is read.
bool looksLikeImageName(String name) {
  final n = name.toLowerCase();
  return n.endsWith('.jpg') ||
      n.endsWith('.jpeg') ||
      n.endsWith('.png') ||
      n.endsWith('.gif') ||
      n.endsWith('.webp') ||
      n.endsWith('.bmp') ||
      n.endsWith('.avif');
}
