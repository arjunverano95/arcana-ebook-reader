// PROVISIONAL. This is the shell lane's stand-in for A1's ReadingPosition.
// It mirrors A1's contract exactly, adds no public members, and is deleted
// when A1's lib/reader/position/reading_position.dart merges
// (DECISION-arcana-2026-12-05-13). Do not build on anything here that A1's
// contract does not name.

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Which kind of renderer a [ReadingPosition] came from.
enum ReadingPositionKind { epub, page }

/// Where the reader is in a book. An immutable value.
///
/// An EPUB position is a CFI, a chapter href plus a progression, or just a
/// whole-book progression. A page position is a 1-based page of a page count.
@immutable
class ReadingPosition {
  /// An EPUB position. At least one of [cfi], [href] or [totalProgression]
  /// should be set, or the position can't be restored.
  const ReadingPosition.epub({
    this.cfi,
    this.href,
    this.progression,
    this.totalProgression,
    this.text,
  }) : kind = ReadingPositionKind.epub,
       page = null,
       pageCount = null;

  /// A page position. [page] is 1-based, with 1 <= [page] <= [pageCount].
  const ReadingPosition.page({
    required int this.page,
    required int this.pageCount,
    this.totalProgression,
  }) : kind = ReadingPositionKind.page,
       cfi = null,
       href = null,
       text = null,
       progression = null;

  final ReadingPositionKind kind;

  /// The EPUB CFI, for an epub position.
  final String? cfi;

  /// The chapter href, for an epub position.
  final String? href;

  /// A snippet of the text at the position, for an epub position.
  final String? text;

  /// The fraction (0.0 to 1.0) through the current chapter, for an epub
  /// position.
  final double? progression;

  /// The fraction (0.0 to 1.0) through the whole book.
  final double? totalProgression;

  /// The 1-based page, for a page position.
  final int? page;

  /// The number of pages, for a page position.
  final int? pageCount;

  /// Whether [other] is the same place in the book, ignoring the text snippet
  /// and the whole-book progression.
  ///
  /// Different kinds are never the same place. Two epub positions that both
  /// have a CFI compare the CFIs. Otherwise they compare the href and the
  /// progression. Two page positions compare the page.
  bool samePlace(ReadingPosition other) {
    if (kind != other.kind) return false;
    switch (kind) {
      case ReadingPositionKind.epub:
        if (cfi != null && other.cfi != null) return cfi == other.cfi;
        if (href != other.href || progression != other.progression) {
          return false;
        }
        // With no href on either side, the whole-book progression is all
        // there is to compare.
        if (href == null) return totalProgression == other.totalProgression;
        return true;
      case ReadingPositionKind.page:
        return page == other.page;
    }
  }

  /// The position as a JSON string: `{"v":1,"kind":...}` and the non-null
  /// fields.
  String encode() {
    final Map<String, Object?> map = <String, Object?>{
      'v': 1,
      'kind': kind.name,
      'cfi': ?cfi,
      'href': ?href,
      'progression': ?progression,
      'totalProgression': ?totalProgression,
      'text': ?text,
      'page': ?page,
      'pageCount': ?pageCount,
    };
    return jsonEncode(map);
  }

  /// The position written by [encode], or null for anything else: null, an
  /// empty string, bad JSON, another version or kind (so the legacy
  /// `{"progress":0.4}` is null), a wrongly typed field, an epub position with
  /// no place in it, or a page outside 1..pageCount. Never throws.
  ///
  /// [progression] and [totalProgression] are clamped to 0.0 to 1.0.
  static ReadingPosition? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final Object? json = jsonDecode(raw);
      if (json is! Map<String, Object?>) return null;
      if (json['v'] != 1) return null;
      final Object? kind = json['kind'];

      final (bool, double?) total = _fraction(json['totalProgression']);
      if (!total.$1) return null;

      if (kind == 'epub') {
        final (bool, double?) chapter = _fraction(json['progression']);
        final (bool, String?) cfi = _string(json['cfi']);
        final (bool, String?) href = _string(json['href']);
        final (bool, String?) text = _string(json['text']);
        if (!chapter.$1 || !cfi.$1 || !href.$1 || !text.$1) return null;
        if (cfi.$2 == null && href.$2 == null && total.$2 == null) return null;
        return ReadingPosition.epub(
          cfi: cfi.$2,
          href: href.$2,
          progression: chapter.$2,
          totalProgression: total.$2,
          text: text.$2,
        );
      }

      if (kind == 'page') {
        final Object? page = json['page'];
        final Object? pageCount = json['pageCount'];
        if (page is! int || pageCount is! int) return null;
        if (page < 1 || page > pageCount) return null;
        return ReadingPosition.page(
          page: page,
          pageCount: pageCount,
          totalProgression: total.$2,
        );
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  /// (ok, value): a missing or null field is ok with a null value, a number is
  /// ok and clamped, anything else is not ok.
  static (bool, double?) _fraction(Object? value) {
    if (value == null) return (true, null);
    if (value is! num) return (false, null);
    final double d = value.toDouble();
    if (d.isNaN) return (false, null);
    return (true, d.clamp(0.0, 1.0));
  }

  static (bool, String?) _string(Object? value) {
    if (value == null) return (true, null);
    if (value is! String) return (false, null);
    return (true, value);
  }

  @override
  bool operator ==(Object other) {
    return other is ReadingPosition &&
        other.kind == kind &&
        other.cfi == cfi &&
        other.href == href &&
        other.text == text &&
        other.progression == progression &&
        other.totalProgression == totalProgression &&
        other.page == page &&
        other.pageCount == pageCount;
  }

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
