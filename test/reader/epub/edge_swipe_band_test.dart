import 'package:arcana_ebook_reader/reader/epub/epub_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('edgeSwipeBand', () {
    const double windowWidth = 412;

    test('zero insets (3-button navigation) give no band', () {
      final band = edgeSwipeBand(
        gestureInsets: EdgeInsets.zero,
        box: const Rect.fromLTWH(0, 0, windowWidth, 915),
        windowWidth: windowWidth,
      );

      expect(band, (left: 0.0, right: 0.0));
    });

    test('a box at the window edges gets the full insets', () {
      final band = edgeSwipeBand(
        gestureInsets: const EdgeInsets.symmetric(horizontal: 24),
        box: const Rect.fromLTWH(0, 0, windowWidth, 915),
        windowWidth: windowWidth,
      );

      expect(band, (left: 24.0, right: 24.0));
    });

    test('a box inset by a wider cutout loses that side of the band', () {
      final band = edgeSwipeBand(
        gestureInsets: const EdgeInsets.symmetric(horizontal: 24),
        box: const Rect.fromLTWH(30, 0, windowWidth - 30, 915),
        windowWidth: windowWidth,
      );

      expect(band, (left: 0.0, right: 24.0));
    });

    test('a box inset by less than the band keeps the remainder', () {
      final band = edgeSwipeBand(
        gestureInsets: const EdgeInsets.symmetric(horizontal: 24),
        box: const Rect.fromLTWH(10, 0, windowWidth - 10, 915),
        windowWidth: windowWidth,
      );

      expect(band, (left: 14.0, right: 24.0));
    });

    test('the band is never negative', () {
      final band = edgeSwipeBand(
        gestureInsets: const EdgeInsets.symmetric(horizontal: 24),
        box: const Rect.fromLTWH(100, 0, 200, 915),
        windowWidth: windowWidth,
      );

      expect(band.left, 0);
      expect(band.right, 0);
    });
  });
}
