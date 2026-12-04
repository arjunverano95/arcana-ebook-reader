import 'dart:convert';

import 'package:arcana_ebook_reader/reader/shell/reading_position_provisional.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ReadingPosition encode and decode', () {
    test('round trips an epub position with only a cfi', () {
      const ReadingPosition position = ReadingPosition.epub(
        cfi: 'epubcfi(/6/4!/4/2)',
      );

      expect(ReadingPosition.decode(position.encode()), position);
    });

    test('round trips an epub position with an href and a progression', () {
      const ReadingPosition position = ReadingPosition.epub(
        href: 'chapter2.xhtml',
        progression: 0.25,
        text: 'It was a dark night',
      );

      expect(ReadingPosition.decode(position.encode()), position);
    });

    test('round trips an epub position with only a totalProgression', () {
      const ReadingPosition position = ReadingPosition.epub(
        totalProgression: 0.4,
      );

      expect(ReadingPosition.decode(position.encode()), position);
    });

    test('round trips an epub position with every field', () {
      const ReadingPosition position = ReadingPosition.epub(
        cfi: 'epubcfi(/6/4)',
        href: 'a.xhtml',
        progression: 0.5,
        totalProgression: 0.1,
        text: 'text',
      );

      expect(ReadingPosition.decode(position.encode()), position);
    });

    test('round trips a page position', () {
      const ReadingPosition position = ReadingPosition.page(
        page: 3,
        pageCount: 10,
        totalProgression: 0.3,
      );

      expect(ReadingPosition.decode(position.encode()), position);
    });

    test('round trips a page position with no totalProgression', () {
      const ReadingPosition position = ReadingPosition.page(
        page: 1,
        pageCount: 1,
      );

      expect(ReadingPosition.decode(position.encode()), position);
    });

    test('encodes v, kind and only the non-null fields', () {
      expect(
        jsonDecode(const ReadingPosition.epub(cfi: 'c').encode()),
        <String, Object?>{'v': 1, 'kind': 'epub', 'cfi': 'c'},
      );
      expect(
        jsonDecode(
          const ReadingPosition.page(
            page: 2,
            pageCount: 5,
            totalProgression: 0.5,
          ).encode(),
        ),
        <String, Object?>{
          'v': 1,
          'kind': 'page',
          'page': 2,
          'pageCount': 5,
          'totalProgression': 0.5,
        },
      );
    });

    test('exposes its fields and kind', () {
      const ReadingPosition epub = ReadingPosition.epub(
        cfi: 'c',
        href: 'h',
        progression: 0.2,
        totalProgression: 0.3,
        text: 't',
      );
      expect(epub.kind, ReadingPositionKind.epub);
      expect(epub.cfi, 'c');
      expect(epub.href, 'h');
      expect(epub.progression, 0.2);
      expect(epub.totalProgression, 0.3);
      expect(epub.text, 't');
      expect(epub.page, isNull);
      expect(epub.pageCount, isNull);

      const ReadingPosition page = ReadingPosition.page(page: 2, pageCount: 4);
      expect(page.kind, ReadingPositionKind.page);
      expect(page.page, 2);
      expect(page.pageCount, 4);
      expect(page.cfi, isNull);
      expect(page.href, isNull);
    });
  });

  group('ReadingPosition.decode returns null', () {
    void expectNull(String? raw) {
      expect(ReadingPosition.decode(raw), isNull, reason: 'for $raw');
    }

    test('for null and an empty string', () {
      expectNull(null);
      expectNull('');
    });

    test('for bad JSON and a non-map', () {
      expectNull('garbage');
      expectNull('{"v":1,');
      expectNull('[1,2]');
      expectNull('"epub"');
      expectNull('42');
      expectNull('null');
    });

    test('for the legacy progress format', () {
      expectNull('{"progress":0.4}');
    });

    test('for another version, or none', () {
      expectNull('{"v":2,"kind":"epub","cfi":"c"}');
      expectNull('{"kind":"epub","cfi":"c"}');
      expectNull('{"v":"1","kind":"epub","cfi":"c"}');
    });

    test('for a kind that is not epub or page', () {
      expectNull('{"v":1,"kind":"pdf","cfi":"c"}');
      expectNull('{"v":1,"cfi":"c"}');
      expectNull('{"v":1,"kind":1,"cfi":"c"}');
    });

    test('for a wrongly typed epub field', () {
      expectNull('{"v":1,"kind":"epub","cfi":5}');
      expectNull('{"v":1,"kind":"epub","href":["a"]}');
      expectNull('{"v":1,"kind":"epub","href":"a","text":false}');
      expectNull('{"v":1,"kind":"epub","href":"a","progression":"0.5"}');
      expectNull('{"v":1,"kind":"epub","cfi":"c","totalProgression":"x"}');
    });

    test('for a wrongly typed page field', () {
      expectNull('{"v":1,"kind":"page","page":"2","pageCount":5}');
      expectNull('{"v":1,"kind":"page","page":2,"pageCount":"5"}');
      expectNull('{"v":1,"kind":"page","page":2.5,"pageCount":5}');
      expectNull(
        '{"v":1,"kind":"page","page":2,"pageCount":5,"totalProgression":"x"}',
      );
    });

    test('for an epub with none of cfi, href or totalProgression', () {
      expectNull('{"v":1,"kind":"epub"}');
      expectNull('{"v":1,"kind":"epub","progression":0.5,"text":"t"}');
    });

    test('for a page out of range, or with a missing field', () {
      expectNull('{"v":1,"kind":"page","page":0,"pageCount":5}');
      expectNull('{"v":1,"kind":"page","page":-1,"pageCount":5}');
      expectNull('{"v":1,"kind":"page","page":6,"pageCount":5}');
      expectNull('{"v":1,"kind":"page","page":1,"pageCount":0}');
      expectNull('{"v":1,"kind":"page","pageCount":5}');
      expectNull('{"v":1,"kind":"page","page":2}');
    });
  });

  group('ReadingPosition.decode', () {
    test('accepts a whole number for a fraction', () {
      expect(
        ReadingPosition.decode(
          '{"v":1,"kind":"epub","href":"a","progression":1}',
        ),
        const ReadingPosition.epub(href: 'a', progression: 1.0),
      );
    });

    test('accepts a page at the first and last page', () {
      expect(
        ReadingPosition.decode('{"v":1,"kind":"page","page":1,"pageCount":5}'),
        const ReadingPosition.page(page: 1, pageCount: 5),
      );
      expect(
        ReadingPosition.decode('{"v":1,"kind":"page","page":5,"pageCount":5}'),
        const ReadingPosition.page(page: 5, pageCount: 5),
      );
    });

    test('treats a null field as missing', () {
      expect(
        ReadingPosition.decode(
          '{"v":1,"kind":"epub","cfi":"c","href":null,"progression":null}',
        ),
        const ReadingPosition.epub(cfi: 'c'),
      );
    });

    test('clamps progression and totalProgression to 0..1', () {
      final ReadingPosition? high = ReadingPosition.decode(
        '{"v":1,"kind":"epub","href":"a","progression":1.7,'
        '"totalProgression":2}',
      );
      expect(high?.progression, 1.0);
      expect(high?.totalProgression, 1.0);

      final ReadingPosition? low = ReadingPosition.decode(
        '{"v":1,"kind":"epub","href":"a","progression":-0.3,'
        '"totalProgression":-1}',
      );
      expect(low?.progression, 0.0);
      expect(low?.totalProgression, 0.0);

      final ReadingPosition? page = ReadingPosition.decode(
        '{"v":1,"kind":"page","page":2,"pageCount":5,"totalProgression":9}',
      );
      expect(page?.totalProgression, 1.0);
    });
  });

  group('ReadingPosition.samePlace', () {
    test('is false for different kinds', () {
      const ReadingPosition epub = ReadingPosition.epub(cfi: 'c');
      const ReadingPosition page = ReadingPosition.page(page: 1, pageCount: 2);

      expect(epub.samePlace(page), isFalse);
      expect(page.samePlace(epub), isFalse);
    });

    test('epub compares the cfis when both have one', () {
      const ReadingPosition a = ReadingPosition.epub(
        cfi: 'c1',
        href: 'x',
        progression: 0.1,
      );
      const ReadingPosition sameCfi = ReadingPosition.epub(
        cfi: 'c1',
        href: 'y',
        progression: 0.9,
      );
      const ReadingPosition otherCfi = ReadingPosition.epub(
        cfi: 'c2',
        href: 'x',
        progression: 0.1,
      );

      expect(a.samePlace(sameCfi), isTrue);
      expect(a.samePlace(otherCfi), isFalse);
    });

    test('epub compares href and progression when a cfi is missing', () {
      const ReadingPosition withCfi = ReadingPosition.epub(
        cfi: 'c1',
        href: 'x',
        progression: 0.1,
      );
      const ReadingPosition noCfi = ReadingPosition.epub(
        href: 'x',
        progression: 0.1,
      );
      const ReadingPosition otherProgression = ReadingPosition.epub(
        href: 'x',
        progression: 0.2,
      );
      const ReadingPosition otherHref = ReadingPosition.epub(
        href: 'y',
        progression: 0.1,
      );

      expect(withCfi.samePlace(noCfi), isTrue);
      expect(noCfi.samePlace(withCfi), isTrue);
      expect(noCfi.samePlace(otherProgression), isFalse);
      expect(noCfi.samePlace(otherHref), isFalse);
    });

    test('epub ignores the text and the totalProgression', () {
      const ReadingPosition a = ReadingPosition.epub(
        href: 'x',
        progression: 0.1,
        totalProgression: 0.2,
        text: 'one',
      );
      const ReadingPosition b = ReadingPosition.epub(
        href: 'x',
        progression: 0.1,
        totalProgression: 0.3,
        text: 'two',
      );

      expect(a.samePlace(b), isTrue);
    });

    test('epub with no href compares the totalProgression', () {
      const ReadingPosition a = ReadingPosition.epub(totalProgression: 0.2);
      const ReadingPosition b = ReadingPosition.epub(totalProgression: 0.2);
      const ReadingPosition c = ReadingPosition.epub(totalProgression: 0.8);

      expect(a.samePlace(b), isTrue);
      expect(a.samePlace(c), isFalse);
    });

    test('page compares the page', () {
      const ReadingPosition a = ReadingPosition.page(
        page: 3,
        pageCount: 10,
        totalProgression: 0.2,
      );
      const ReadingPosition sameAfterReflow = ReadingPosition.page(
        page: 3,
        pageCount: 12,
        totalProgression: 0.25,
      );
      const ReadingPosition other = ReadingPosition.page(
        page: 4,
        pageCount: 10,
      );

      expect(a.samePlace(sameAfterReflow), isTrue);
      expect(a.samePlace(other), isFalse);
    });
  });

  group('ReadingPosition value equality', () {
    test('equal positions are == and share a hashCode', () {
      const ReadingPosition a = ReadingPosition.epub(
        cfi: 'c',
        href: 'h',
        progression: 0.5,
        totalProgression: 0.1,
        text: 't',
      );
      const ReadingPosition b = ReadingPosition.epub(
        cfi: 'c',
        href: 'h',
        progression: 0.5,
        totalProgression: 0.1,
        text: 't',
      );

      expect(a, b);
      expect(a.hashCode, b.hashCode);

      const ReadingPosition p = ReadingPosition.page(page: 2, pageCount: 9);
      const ReadingPosition q = ReadingPosition.page(page: 2, pageCount: 9);
      expect(p, q);
      expect(p.hashCode, q.hashCode);
    });

    test('a difference in any field breaks ==', () {
      const ReadingPosition base = ReadingPosition.epub(
        cfi: 'c',
        href: 'h',
        progression: 0.5,
        totalProgression: 0.1,
        text: 't',
      );
      final List<ReadingPosition> others = <ReadingPosition>[
        const ReadingPosition.epub(
          cfi: 'other',
          href: 'h',
          progression: 0.5,
          totalProgression: 0.1,
          text: 't',
        ),
        const ReadingPosition.epub(
          cfi: 'c',
          href: 'other',
          progression: 0.5,
          totalProgression: 0.1,
          text: 't',
        ),
        const ReadingPosition.epub(
          cfi: 'c',
          href: 'h',
          progression: 0.6,
          totalProgression: 0.1,
          text: 't',
        ),
        const ReadingPosition.epub(
          cfi: 'c',
          href: 'h',
          progression: 0.5,
          totalProgression: 0.2,
          text: 't',
        ),
        const ReadingPosition.epub(
          cfi: 'c',
          href: 'h',
          progression: 0.5,
          totalProgression: 0.1,
          text: 'other',
        ),
        const ReadingPosition.page(page: 1, pageCount: 2),
      ];
      for (final ReadingPosition other in others) {
        expect(base == other, isFalse, reason: '$other');
      }

      const ReadingPosition page = ReadingPosition.page(
        page: 2,
        pageCount: 9,
        totalProgression: 0.2,
      );
      expect(
        page == const ReadingPosition.page(page: 3, pageCount: 9),
        isFalse,
      );
      expect(
        page == const ReadingPosition.page(page: 2, pageCount: 10),
        isFalse,
      );
      expect(
        page ==
            const ReadingPosition.page(
              page: 2,
              pageCount: 9,
              totalProgression: 0.3,
            ),
        isFalse,
      );
    });
  });
}
