/// Why an import failed (release plan E2). Every failure [prepareImport]
/// reports is an [ImportException] carrying one of these kinds. Nothing else
/// escapes, so the app can map each kind to one message.
enum ImportErrorKind {
  /// The file has no bytes, or holds no text at all.
  empty,

  /// The file ends before its own structure does (cut-off download or copy).
  truncated,

  /// The structure is there but invalid: bad offsets, a bad compressed
  /// stream, a CRC mismatch, malformed XML, a missing required part.
  corrupt,

  /// No ebook signature matched (an image, an executable, random bytes).
  unknownFormat,

  /// A format we recognise but do not import: CBR, CB7, DjVu, DOCX, ODT,
  /// RTF, HTML, KFX, Topaz, other PDB readers. See [ImportException.detected].
  unsupportedFormat,

  /// A known container using a compression we do not decode: MOBI HUFF/CDIC,
  /// or a ZIP method other than store/deflate.
  unsupportedCompression,

  /// DRM: MOBI encryption, EPUB with LCP/Adobe rights or encrypted content,
  /// or an encrypted ZIP entry.
  drmProtected,

  /// A safety limit was hit (an oversized entry, a ZIP bomb, a huge record).
  tooLarge,

  /// The source could not be read, or the output could not be written.
  io,
}

class ImportException implements Exception {
  final ImportErrorKind kind;
  final String message;

  /// What the file looked like when that is known, e.g. `cbr`, `kfx`,
  /// `mobi7`, `zip`, `png image`.
  final String? detected;

  const ImportException(this.kind, this.message, {this.detected});

  @override
  String toString() =>
      'ImportException(${kind.name}${detected == null ? '' : ', $detected'}): $message';
}

Never corrupt(String message, {String? detected}) =>
    throw ImportException(ImportErrorKind.corrupt, message, detected: detected);

Never truncated(String message, {String? detected}) => throw ImportException(
  ImportErrorKind.truncated,
  message,
  detected: detected,
);

Never tooLarge(String message) =>
    throw ImportException(ImportErrorKind.tooLarge, message);
