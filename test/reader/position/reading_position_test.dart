import 'dart:convert';

import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:flutter_test/flutter_test.dart';

const _epub = ReadingPosition.epub(
  cfi: 'epubcfi(/6/14!/4/2/10/1:0)',
  href: 'part0004.xhtml',
  progression: 0.37,
  totalProgression: 0.41,
  text: '...down the Rabbit-Hole...',
);

const _page = ReadingPosition.page(
  page: 42,
  pageCount: 310,
  totalProgression: 0.135,
);

String _json(Map<String, Object?> map) => jsonEncode(map);

Map<String, Object?> _pageJson({
  Object? v = 1,
  Object? page = 1,
  Object? pageCount = 2,
  Object? totalProgression = 0.5,
}) => {
  'v': v,
  'kind': 'page',
  'page': page,
  'pageCount': pageCount,
  'totalProgression': totalProgression,
};

void main() {
  group('round trip', () {
    test('epub', () {
      expect(ReadingPosition.decode(_epub.encode()), _epub);
    });

    test('page', () {
      expect(ReadingPosition.decode(_page.encode()), _page);
    });

    test('href-only epub (a contents target)', () {
      const target = ReadingPosition.epub(href: 'ch3.xhtml');
      expect(ReadingPosition.decode(target.encode()), target);
    });

    test('totalProgression-only epub', () {
      const target = ReadingPosition.epub(totalProgression: 0.25);
      expect(ReadingPosition.decode(target.encode()), target);
    });

    test('page without totalProgression', () {
      const target = ReadingPosition.page(page: 3, pageCount: 9);
      expect(ReadingPosition.decode(target.encode()), target);
    });

    test('the last page', () {
      const target = ReadingPosition.page(
        page: 10,
        pageCount: 10,
        totalProgression: 1,
      );
      expect(ReadingPosition.decode(target.encode()), target);
    });
  });

  group('encode', () {
    test('epub has the documented shape', () {
      expect(jsonDecode(_epub.encode()), {
        'v': 1,
        'kind': 'epub',
        'cfi': 'epubcfi(/6/14!/4/2/10/1:0)',
        'href': 'part0004.xhtml',
        'progression': 0.37,
        'totalProgression': 0.41,
        'text': '...down the Rabbit-Hole...',
      });
    });

    test('page has the documented shape', () {
      expect(jsonDecode(_page.encode()), {
        'v': 1,
        'kind': 'page',
        'page': 42,
        'pageCount': 310,
        'totalProgression': 0.135,
      });
    });

    test('null keys are omitted', () {
      const target = ReadingPosition.epub(href: 'ch3.xhtml');
      expect(jsonDecode(target.encode()), {
        'v': 1,
        'kind': 'epub',
        'href': 'ch3.xhtml',
      });
      const bare = ReadingPosition.page(page: 1, pageCount: 2);
      expect(jsonDecode(bare.encode()), {
        'v': 1,
        'kind': 'page',
        'page': 1,
        'pageCount': 2,
      });
    });
  });

  group('decode is null (start) and never throws', () {
    test('null and empty', () {
      expect(ReadingPosition.decode(null), isNull);
      expect(ReadingPosition.decode(''), isNull);
    });

    test('the old row shape', () {
      expect(ReadingPosition.decode('{"progress":0.3}'), isNull);
    });

    test('garbage text', () {
      expect(ReadingPosition.decode('garbage{'), isNull);
    });

    test('JSON that is not an object', () {
      expect(ReadingPosition.decode('[]'), isNull);
      expect(ReadingPosition.decode('42'), isNull);
      expect(ReadingPosition.decode('"epub"'), isNull);
      expect(ReadingPosition.decode('null'), isNull);
    });

    test('an empty object', () {
      expect(ReadingPosition.decode('{}'), isNull);
    });

    test('version 2, missing, string and 1.0', () {
      expect(ReadingPosition.decode(_json(_pageJson(v: 2))), isNull);
      expect(
        ReadingPosition.decode(
          _json({
            'kind': 'page',
            'page': 1,
            'pageCount': 2,
            'totalProgression': 0.5,
          }),
        ),
        isNull,
      );
      expect(ReadingPosition.decode(_json(_pageJson(v: '1'))), isNull);
      expect(ReadingPosition.decode(_json(_pageJson(v: 1.0))), isNull);
    });

    test('an unknown or missing kind', () {
      expect(
        ReadingPosition.decode(
          _json({'v': 1, 'kind': 'audio', 'totalProgression': 0.5}),
        ),
        isNull,
      );
      expect(
        ReadingPosition.decode(_json({'v': 1, 'totalProgression': 0.5})),
        isNull,
      );
    });

    test('an epub with none of cfi, href or totalProgression', () {
      expect(
        ReadingPosition.decode(
          _json({'v': 1, 'kind': 'epub', 'progression': 0.5, 'text': 'x'}),
        ),
        isNull,
      );
    });

    test('an epub field of the wrong type', () {
      for (final field in ['cfi', 'href', 'text']) {
        expect(
          ReadingPosition.decode(
            _json({
              'v': 1,
              'kind': 'epub',
              'href': 'a.xhtml',
              field: 7,
              'totalProgression': 0.5,
            }),
          ),
          isNull,
          reason: field,
        );
      }
      expect(
        ReadingPosition.decode(
          _json({
            'v': 1,
            'kind': 'epub',
            'href': 'a.xhtml',
            'progression': 'half',
          }),
        ),
        isNull,
      );
      expect(
        ReadingPosition.decode(
          _json({'v': 1, 'kind': 'epub', 'totalProgression': '0.5'}),
        ),
        isNull,
      );
    });

    test('a page out of range', () {
      for (final (page, count) in [(0, 10), (11, 10), (-1, 10), (1, 0)]) {
        expect(
          ReadingPosition.decode(
            _json(_pageJson(page: page, pageCount: count)),
          ),
          isNull,
          reason: 'page $page of $count',
        );
      }
    });

    test('a page whose numbers are not ints', () {
      for (final bad in <Object?>[42.0, '42', null]) {
        expect(
          ReadingPosition.decode(_json(_pageJson(page: bad, pageCount: 310))),
          isNull,
          reason: 'page $bad',
        );
        expect(
          ReadingPosition.decode(_json(_pageJson(page: 1, pageCount: bad))),
          isNull,
          reason: 'pageCount $bad',
        );
      }
    });

    test('a page with a non-numeric totalProgression', () {
      expect(
        ReadingPosition.decode(_json(_pageJson(totalProgression: 'x'))),
        isNull,
      );
    });
  });

  group('progression clamps', () {
    test('totalProgression above 1 becomes 1', () {
      final decoded = ReadingPosition.decode(
        _json(_pageJson(totalProgression: 1.7)),
      );
      expect(decoded?.totalProgression, 1.0);
    });

    test('totalProgression below 0 becomes 0', () {
      final decoded = ReadingPosition.decode(
        _json({'v': 1, 'kind': 'epub', 'totalProgression': -3}),
      );
      expect(decoded?.totalProgression, 0.0);
    });

    test('an int totalProgression is accepted', () {
      final decoded = ReadingPosition.decode(
        _json({'v': 1, 'kind': 'epub', 'totalProgression': 1}),
      );
      expect(decoded?.totalProgression, 1.0);
    });

    test('epub progression is clamped', () {
      final decoded = ReadingPosition.decode(
        _json({'v': 1, 'kind': 'epub', 'href': 'a.xhtml', 'progression': 4}),
      );
      expect(decoded?.progression, 1.0);
    });
  });

  group('samePlace', () {
    test('epub with cfi on both sides compares the cfi only', () {
      const a = ReadingPosition.epub(
        cfi: 'epubcfi(/6/2)',
        href: 'a.xhtml',
        progression: 0.1,
      );
      const sameCfi = ReadingPosition.epub(
        cfi: 'epubcfi(/6/2)',
        href: 'b.xhtml',
        progression: 0.9,
      );
      const otherCfi = ReadingPosition.epub(
        cfi: 'epubcfi(/6/4)',
        href: 'a.xhtml',
        progression: 0.1,
      );
      expect(a.samePlace(sameCfi), isTrue);
      expect(a.samePlace(otherCfi), isFalse);
    });

    test('epub without a cfi compares href and progression', () {
      const a = ReadingPosition.epub(
        href: 'a.xhtml',
        progression: 0.3,
        totalProgression: 0.1,
      );
      const same = ReadingPosition.epub(
        href: 'a.xhtml',
        progression: 0.3,
        totalProgression: 0.2,
      );
      const otherProgression = ReadingPosition.epub(
        href: 'a.xhtml',
        progression: 0.4,
      );
      const otherHref = ReadingPosition.epub(href: 'b.xhtml', progression: 0.3);
      expect(a.samePlace(same), isTrue);
      expect(a.samePlace(otherProgression), isFalse);
      expect(a.samePlace(otherHref), isFalse);
    });

    test('an absent progression equals an absent progression', () {
      const a = ReadingPosition.epub(href: 'a.xhtml');
      const b = ReadingPosition.epub(href: 'a.xhtml', totalProgression: 0.5);
      const withProgression = ReadingPosition.epub(
        href: 'a.xhtml',
        progression: 0.5,
      );
      expect(a.samePlace(b), isTrue);
      expect(a.samePlace(withProgression), isFalse);
    });

    test('a cfi on one side only falls back to href and progression', () {
      const withCfi = ReadingPosition.epub(
        cfi: 'epubcfi(/6/2)',
        href: 'a.xhtml',
        progression: 0.3,
      );
      const withoutCfi = ReadingPosition.epub(
        href: 'a.xhtml',
        progression: 0.3,
      );
      expect(withCfi.samePlace(withoutCfi), isTrue);
      expect(withoutCfi.samePlace(withCfi), isTrue);
    });

    test('page compares the page only', () {
      const a = ReadingPosition.page(
        page: 5,
        pageCount: 10,
        totalProgression: 0.4,
      );
      const same = ReadingPosition.page(
        page: 5,
        pageCount: 12,
        totalProgression: 0.5,
      );
      const other = ReadingPosition.page(page: 6, pageCount: 10);
      expect(a.samePlace(same), isTrue);
      expect(a.samePlace(other), isFalse);
    });

    test('different kinds are never the same place', () {
      const bareEpub = ReadingPosition.epub();
      expect(_epub.samePlace(_page), isFalse);
      expect(_page.samePlace(_epub), isFalse);
      expect(bareEpub.samePlace(_page), isFalse);
    });
  });

  group('equality', () {
    test('equal values share a hashCode', () {
      final epub = ReadingPosition.decode(_epub.encode());
      expect(epub, _epub);
      expect(epub.hashCode, _epub.hashCode);
      final page = ReadingPosition.decode(_page.encode());
      expect(page, _page);
      expect(page.hashCode, _page.hashCode);
    });

    test('different values are not equal', () {
      expect(_epub == _page, isFalse);
      expect(
        _page ==
            const ReadingPosition.page(
              page: 43,
              pageCount: 310,
              totalProgression: 0.135,
            ),
        isFalse,
      );
    });
  });
}
