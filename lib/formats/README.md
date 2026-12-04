# lib/formats: the import converters

Pure Dart (no Flutter import), about 5,100 lines. It lives in the app as `lib/formats/`. Its one public library is `formats.dart`, and everything under `src/` is private to it. `registry.dart` sits beside it, and `formats.dart` exports only `convertedPathFor` and `converterVersion` from it.

## API

```dart
import 'package:arcana_ebook_reader/formats/formats.dart';

final r = await prepareImport(File(path), outDir: Directory(appBooksDir)); // runs on its own isolate
r.format        // BookFormat: epub pdf mobi7 kf8 palmDoc fb2 fb2Zip txt cbz (from content, never the extension); Books.fileType stores BookFormat.name
r.converterVersion // int for a converted book, null for epub pdf cbz
r.reader        // ReaderKind: epub pdf cbz, i.e. which reader opens readablePath
r.readablePath  // the source itself (epub/pdf/cbz), or <outDir>/<sha256>.v<converterVersion>.epub when converted (convertedPathFor)
r.converted     // true for mobi7 kf8 palmDoc fb2 fb2Zip txt
r.metadata      // title (never empty), authors, language, publisher, description, cover + coverMediaType, pageCount (pdf/cbz)
r.sha256        // hex SHA-256 of the source bytes: the L7 duplicate key
r.sourceBytes
r.detectedBy    // why the detector chose the format, for logs and bug reports
r.warnings      // non-fatal: a skipped bad image, a guessed encoding, a rebuilt part
```

Everything else is an `ImportException(kind, message, {detected})`. The message is written for the user, `detected` names what was found (`'cbr'`, `'txt-big5'`, …), and the kinds are:

| kind | when |
| --- | --- |
| `empty` | 0 bytes |
| `truncated` | the file ends early (no `%%EOF`, a missing ZIP central directory, PDB records past the end, unclosed FB2) |
| `corrupt` | the structure is damaged (CRC mismatch, a PalmDOC back-reference before the start, bad XML, no readable pages) |
| `unknownFormat` | not a book (an image, an executable, random bytes, a ZIP of other files) |
| `unsupportedFormat` | a book format v1 doesn't import: CBR, CB7, DjVu, LIT, KFX, HTML, RTF, ODF, DOCX, eReader PDB, Big5 text, or a format cut from the v1 set |
| `unsupportedCompression` | MOBI/PDB HUFF/CDIC, or a ZIP method other than stored/deflate, or a non-Flate PDF xref stream |
| `drmProtected` | Adobe `rights.xml`, LCP, AES `encryption.xml`, MOBI encryption ≠ 0, encrypted ZIP entries. IDPF font obfuscation alone is **not** DRM |
| `tooLarge` | above a cap below, or out of memory |
| `io` | cannot read the source or write `outDir` |

A message containing "unexpected" means a bug got through (an `Error` caught by the catch-all). The tests fail on it.

Also exported (the whole public set is these and the types above: `ImportException`, `ImportErrorKind`, `BookFormat`, `BookMetadata`, `ImportResult`, `NavPoint`, `ReaderKind`): `prepareImportSync` (the same call without the isolate, for tests and tools), `detectFormat(File)` returning `(format, why)` without converting or applying the v1 set, `titleFromFileName`, and `convertedPathFor` with `converterVersion`.

`Books.fileType` stores `BookFormat.name` (`r.format.name`). The converted file is `<outDir>/<sha256>.v<converterVersion>.epub`, which is `convertedPathFor(sha256, converterVersion, booksDir: outDir.path)`.

## The registry (`registry.dart`)

This section is for maintainers: the registry is internal to `lib/formats`, so none of its names are exported from `formats.dart` except `convertedPathFor` and `converterVersion`. Code inside the library and the tests import `registry.dart` directly.

The registry maps each format id to its detector and its handler. `prepare.dart` looks the entry up from what the content sniffer found and calls the handler, so there is no per-format `switch` in it. The ids are internal to `prepareImport`: they key the v1 gate and the cut order, and no `ImportResult` carries one.

| id | `BookFormat`s it covers (its detector) | reader | converts |
| --- | --- | --- | --- |
| `epub` | `epub` | epub | no |
| `pdf` | `pdf` | pdf | no |
| `txt` | `txt` | epub | yes |
| `kf8` | `kf8` | epub | yes |
| `mobi` | `mobi7`, `palmDoc` | epub | yes |
| `fb2` | `fb2`, `fb2Zip` | epub | yes |
| `cbz` | `cbz` | cbz | no |

- **Ids:** `FormatIds.epub` … `FormatIds.cbz`. The ids are closed.
- **Entry:** `FormatEntry` has `id`, `displayName` (used in user messages), `formats`, `reader`, `converts` and `handler`. The table is `formatRegistry`; `entryForFormat(BookFormat)` looks an entry up.
- **Handler:** `HandlerResult Function(FormatInput)` reads the metadata and cover and, when the entry converts, writes the EPUB through `FormatInput.writer`. The result is `(meta, toc)`, with an empty `toc` for a book read in place.
- **The v1 set:** `v1Formats` is the `Set<String>` of enabled ids, all seven today. The cut order (master plan, "The cut order") removes an id here. A detected format whose id is not in it fails with `ImportException(unsupportedFormat, '<name> files are not supported yet', detected: <id>)` (E1), from `prepareImportSync` (and so `prepareImport`). `detectFormat` is the raw detector and does not apply it.
- **`converterVersion`:** `const int converterVersion = 1`. Bump it whenever any converter's output bytes change, because a saved reading position (a CFI) is only stable for the same converter output.
- **`convertedPathFor(hash, converterVersion, {required booksDir})`:** gives `<booksDir>/<hash>.v<converterVersion>.epub`. `booksDir` is named because this library is pure Dart and cannot know the app's directory.

## Port notes

- **Dependencies:** the app's `pubspec.yaml` pins these four exactly. Nothing else in `lib/formats` imports a package.

  | package | version | licence | pulls in |
  | --- | --- | --- | --- |
  | `xml` | 6.6.1 | MIT | petitparser 7.0.2 (MIT), collection 1.19.1, meta 1.19.0 (BSD-3-Clause) |
  | `html` | 0.15.7 | MIT | csslib 1.0.2, source_span 1.10.2, path 1.9.1, term_glyph 1.2.2, collection (all BSD-3-Clause) |
  | `charset` | 2.0.1 | Apache-2.0 (no NOTICE file) | nothing |
  | `crypto` | 3.0.8 | BSD-3-Clause | nothing |

  `lib/formats` uses no package beyond these four.
- **Imports:** the `dart:` libraries used are `io`, `isolate`, `typed_data`, `convert` and `collection`. `dart:io` is fine on Android.
- **Isolate:** `prepareImport` already runs on its own isolate, so call it straight from the UI. `ImportException` crosses the isolate boundary intact.
- **Output:** converted books are written to `<outDir>/<sha256>.v<converterVersion>.epub.part`, then renamed to `convertedPathFor(sha256, converterVersion, booksDir: outDir.path)`. A failed conversion removes its own `.part`. Re-importing the same bytes with the same converter version overwrites the same file, so the hash and the version are the file name.
- **PDF covers:** none. Pure Dart can't render a page, so the app renders page 1 with pdfrx for the thumbnail.
- **Tests and fixtures:** the tests live in `test/formats/` and the fixtures in `test/fixtures/`, which `test/fixtures/make_fixtures.dart` generates.

## Caps

| what | cap |
| --- | --- |
| TXT source | 256 MB, streamed; 64 MB in Shift_JIS, EUC-JP, GBK or EUC-KR, whose `charset` decoders take the whole input |
| FB2 source, or the `.fb2` inside an FB2.ZIP | 512 MB |
| one FB2 `<binary>` | 48 MB of base64 |
| one PDB record | 16 MB |
| one EPUB/OPF XML entry | 16 MB |
| a cover image | 32 MB |
| ZIP entries | 200,000 |
| ZIP CRC verification (EPUB, CBZ) | inflates up to 4 GB |

## How each format is handled

| format | detected by | result |
| --- | --- | --- |
| EPUB | ZIP + `mimetype`/`container.xml` + OPF | inspected: CRC-verified, metadata, cover (EPUB 3 `cover-image`, EPUB 2 `meta cover`, then a heuristic) |
| PDF | `%PDF-` | inspected: classic xref with `/Prev` and XRefStm, xref streams (Flate, PNG predictors), object streams, scan-and-repair with a warning; Info title/author in UTF-16BE, UTF-8 or PDFDocEncoding; page count; `/Encrypt` gives a warning |
| CBZ | ZIP of images | inspected: pages in natural order (`p2` before `p10`), `__MACOSX` and dotfiles skipped, ComicInfo.xml (title, `Series #Number`, writers, summary, publisher, language, FrontCover page) |
| MOBI7 | PDB `BOOKMOBI`, MOBI header, no KF8 | → EPUB 3: PalmDOC LZ77, EXTH metadata, cover, images, `filepos` links, TOC from the NCX index, else each part's first h1–h3 |
| KF8 / AZW3 | `BOOKMOBI` + KF8 boundary or version 8 | → EPUB 3: skeleton/fragment reassembly, `kindle:embed/flow/pos` rewritten, `aid` → `id`, flows as CSS/SVG, NCX TOC; dangling refs dropped; parts that aren't well-formed are rebuilt through the html5 parser with a warning |
| PalmDOC | PDB `TEXtREAd` | → EPUB 3 through the TXT path |
| FB2 | XML root `FictionBook` (any encoding the prolog declares) | → EPUB 3, streamed: title-info (title, authors, language, annotation, publisher), coverpage, nested sections → nested TOC, notes bodies, tables, poems, epigraphs, images; ids made into XML names on both ends of every link |
| FB2.ZIP | ZIP with a single `.fb2` | the same, streamed out of the ZIP |
| TXT | text heuristics after every binary format fails | → EPUB 3, streamed: BOM, UTF-16 without a BOM, strict UTF-8, then scored windows-1252/1250/1251, KOI8-R, Shift_JIS, EUC-JP, GBK, EUC-KR, falling back to windows-1252; a guess under 0.6 confidence adds a warning. Split into parts at chapter headings ("Chapter 12", "Глава 5", "第十二章", …) or every ~40,000 characters |

## Known gaps

- **Big5:** refused as `unsupportedFormat` `'txt-big5'`, never imported as mojibake. The only Dart Big5 table is MPL-2.0.
- **HUFF/CDIC:** refused as `unsupportedCompression`, since no public-domain sample exists to test a decoder against.
- **KF8 embedded fonts** are dropped. Their `@font-face` rules are removed, and each font gives a warning: "resource N is not an image (FONT); its references were removed".
- **EPUB passthrough** isn't repaired. A broken EPUB opens as the publisher made it, as long as its ZIP and OPF are sound.

## Measured (AOT `dart compile exe`, desktop x64, one process per book, file cache warm)

| book | size | time | peak RSS (baseline 18 MB) |
| --- | --- | --- | --- |
| pg1342 KF8 (the largest corpus book) | 25.2 MB | 657–710 ms | 82 MB |
| pg1342 MOBI7 | 25.1 MB | 547–656 ms | 71 MB |
| pg1342 EPUB (inspect + CRC) | 23.7 MB | 326–347 ms | 52 MB |
| pg23962 TXT, UTF-8 | 2.2 MB | 129–267 ms | 44 MB |
| pg23962 TXT, GBK (a whole-input codec) | 1.5 MB | 287–335 ms | 87 MB |
| 40 × pg23962 TXT (streaming check) | 86.3 MB | 5.6–5.7 s | 51 MB |
| Pushkin FB2 | 0.3 MB | 28 ms | 25 MB |

These are desktop numbers, taken with a one-off AOT harness outside this repo. Expect a phone to be several times slower, though this hasn't been measured.
