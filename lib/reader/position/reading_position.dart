import 'dart:convert';

enum ReadingPositionKind { epub, page }

/// Where a reader is in a book: an EPUB locator or a fixed-layout page. The
/// start of a book is `null`, never a position. Pure Dart so adapters and the
/// database layer can share it.
///
/// Stored as one JSON object carrying `"v": 1`; null fields are left out.
/// [decode] never throws: anything it does not recognise is `null`.
class ReadingPosition {
  /// An EPUB position. Every field is optional because a contents target is
  /// href-only; [decode] still requires one of [cfi], [href] or
  /// [totalProgression].
  const ReadingPosition.epub({
    this.cfi,
    this.href,
    this.progression,
    this.totalProgression,
    this.text,
  }) : kind = ReadingPositionKind.epub,
       page = null,
       pageCount = null;

  /// A fixed-layout position. [page] is 1-based: `1 <= page <= pageCount`.
  const ReadingPosition.page({
    required int this.page,
    required int this.pageCount,
    this.totalProgression,
  }) : kind = ReadingPositionKind.page,
       cfi = null,
       href = null,
       progression = null,
       text = null;

  /// Schema version written to and required from the JSON.
  static const int version = 1;

  final ReadingPositionKind kind;
  final String? cfi;
  final String? href;
  final String? text;

  /// Progress within the chapter at [href], 0.0 to 1.0 (epub only).
  final double? progression;

  /// Overall progress through the book, 0.0 to 1.0.
  final double? totalProgression;

  final int? page;
  final int? pageCount;

  /// Reads a stored string. `null` means "start": [raw] is null or empty, is
  /// not JSON, or does not describe a valid position.
  static ReadingPosition? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final v = json['v'];
    if (v is! int || v != version) return null;

    final progression = json['progression'];
    final totalProgression = json['totalProgression'];
    if (!_isUnitCandidate(progression) || !_isUnitCandidate(totalProgression)) {
      return null;
    }
    final progressionValue = _unit(progression);
    final totalValue = _unit(totalProgression);

    switch (json['kind']) {
      case 'epub':
        final cfi = json['cfi'];
        final href = json['href'];
        final text = json['text'];
        if (cfi != null && cfi is! String) return null;
        if (href != null && href is! String) return null;
        if (text != null && text is! String) return null;
        if (cfi == null && href == null && totalValue == null) return null;
        return ReadingPosition.epub(
          cfi: cfi as String?,
          href: href as String?,
          progression: progressionValue,
          totalProgression: totalValue,
          text: text as String?,
        );
      case 'page':
        final page = json['page'];
        final pageCount = json['pageCount'];
        if (page is! int || pageCount is! int) return null;
        if (pageCount < 1 || page < 1 || page > pageCount) return null;
        return ReadingPosition.page(
          page: page,
          pageCount: pageCount,
          totalProgression: totalValue,
        );
      default:
        return null;
    }
  }

  /// The stored JSON: `"v": 1`, the kind, and every non-null field.
  String encode() => jsonEncode({
    'v': version,
    'kind': kind.name,
    if (cfi != null) 'cfi': cfi,
    if (href != null) 'href': href,
    if (progression != null) 'progression': progression,
    if (totalProgression != null) 'totalProgression': totalProgression,
    if (text != null) 'text': text,
    if (page != null) 'page': page,
    if (pageCount != null) 'pageCount': pageCount,
  });

  /// Whether both positions point at the same place, ignoring how far through
  /// the book the reader is. Different kinds are never the same place.
  ///
  /// Epub: the cfi when both have one, otherwise the href and progression
  /// (a missing value equals a missing value). Page: the page.
  bool samePlace(ReadingPosition other) {
    if (kind != other.kind) return false;
    switch (kind) {
      case ReadingPositionKind.epub:
        if (cfi != null && other.cfi != null) return cfi == other.cfi;
        return href == other.href && progression == other.progression;
      case ReadingPositionKind.page:
        return page == other.page;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ReadingPosition &&
      other.kind == kind &&
      other.cfi == cfi &&
      other.href == href &&
      other.text == text &&
      other.progression == progression &&
      other.totalProgression == totalProgression &&
      other.page == page &&
      other.pageCount == pageCount;

  @override
  int get hashCode => Object.hash(
    kind,
    cfi,
    href,
    text,
    progression,
    totalProgression,
    page,
    pageCount,
  );

  @override
  String toString() => 'ReadingPosition(${encode()})';
}

/// Absent, or a finite number.
bool _isUnitCandidate(Object? value) =>
    value == null || (value is num && value.isFinite);

/// A present number clamped to 0..1, or `null` when absent.
double? _unit(Object? value) =>
    value is num ? value.toDouble().clamp(0.0, 1.0) : null;
