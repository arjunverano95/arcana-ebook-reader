import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json() => {
  'startCfi': 'epubcfi(/6/4!/4/2/1:0)',
  'endCfi': 'epubcfi(/6/4!/4/2/1:10)',
  'startXpath': null,
  'endXpath': null,
  'progress': 0.25,
  'chapterPage': 2,
  'chapterTotalPages': 9,
  'printedPage': null,
};

void main() {
  group('EpubLocation href and locationsReady', () {
    test('fromJson reads href and locationsReady', () {
      final location = EpubLocation.fromJson({
        ..._json(),
        'href': 'OEBPS/ch1.xhtml',
        'locationsReady': true,
      });

      expect(location.href, 'OEBPS/ch1.xhtml');
      expect(location.locationsReady, isTrue);
    });

    test('fromJson without either key gives null and false', () {
      final location = EpubLocation.fromJson(_json());

      expect(location.href, isNull);
      expect(location.locationsReady, isFalse);
    });

    test('fromJson treats null values like absent keys', () {
      final location = EpubLocation.fromJson({
        ..._json(),
        'href': null,
        'locationsReady': null,
      });

      expect(location.href, isNull);
      expect(location.locationsReady, isFalse);
    });

    test('toJson round-trips both', () {
      final original = EpubLocation.fromJson({
        ..._json(),
        'href': 'OEBPS/ch1.xhtml',
        'locationsReady': true,
      });

      final json = original.toJson();
      expect(json['href'], 'OEBPS/ch1.xhtml');
      expect(json['locationsReady'], isTrue);

      final decoded = EpubLocation.fromJson(json);
      expect(decoded.href, 'OEBPS/ch1.xhtml');
      expect(decoded.locationsReady, isTrue);
    });

    test('the constructor defaults to no href and locations not ready', () {
      final location = EpubLocation(startCfi: 'a', endCfi: 'b', progress: 0);

      expect(location.href, isNull);
      expect(location.locationsReady, isFalse);
    });
  });
}
