import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('epubView.js loadBook leaves #viewer sized by CSS', () {
    final file = File(
      'third_party/flutter_epub_viewer/lib/assets/webpage/html/epubView.js',
    );
    final src = file.readAsStringSync();

    test('the file still defines loadBook', () {
      expect(src, contains('function loadBook('));
    });

    test('loadBook writes no inline height on #viewer', () {
      final write = RegExp(
        r'''getElementById\(\s*['"]viewer['"]\s*\)\s*\.style\.height\s*=''',
      );
      expect(
        write.hasMatch(src),
        isFalse,
        reason:
            'A bare innerHeight of 0 becomes a sticky height: 0px, and swipe.html\'s '
            'centred body then puts the page half a viewport down.',
      );
    });

    test('no style.height = viewportHeight and no viewportHeight = window.innerHeight', () {
      expect(
        RegExp(r'style\.height\s*=\s*viewportHeight').hasMatch(src),
        isFalse,
      );
      expect(
        RegExp(r'viewportHeight\s*=\s*window\.innerHeight').hasMatch(src),
        isFalse,
      );
    });
  });
}
