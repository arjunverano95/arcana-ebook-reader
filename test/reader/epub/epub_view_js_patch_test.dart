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

  group(
    'epubView.js detectSwipe ignores swipes from the system gesture band',
    () {
      final file = File(
        'third_party/flutter_epub_viewer/lib/assets/webpage/html/epubView.js',
      );
      final src = file.readAsStringSync().replaceAll('\r\n', '\n');

      /// The source from [start] to the next top-level function (or the end).
      String body(String start) {
        final from = src.indexOf(start);
        expect(from, isNonNegative, reason: '$start is missing');
        final next = src.indexOf('\nfunction ', from + start.length);
        return next < 0 ? src.substring(from) : src.substring(from, next);
      }

      test('the band is held in a global with a setter', () {
        expect(src, contains('function setEdgeSwipeInsets('));
        expect(src, contains('var edgeSwipeInsets'));
      });

      test(
        'detectSwipe records fromEdge at touchstart and checks the band',
        () {
          final swipe = body('function detectSwipe(');
          expect(swipe, contains('startsInEdgeBand('));
          expect(swipe, contains('swipe_det.fromEdge'));
        },
      );

      test('touchend returns on fromEdge before the horizontal detection', () {
        final swipe = body('function detectSwipe(');
        final check = swipe.indexOf('if (swipe_det.fromEdge)');
        final detect = swipe.indexOf('//horizontal detection');
        expect(check, isNonNegative);
        expect(detect, isNonNegative);
        expect(check, lessThan(detect));
      });

      test('loadBook does not reset the band', () {
        expect(body('function loadBook('), isNot(contains('edgeSwipeInsets')));
      });

      test('there is no touchcancel listener in detectSwipe', () {
        expect(body('function detectSwipe('), isNot(contains('touchcancel')));
      });
    },
  );

  group('epubView.js loadBook shows the open again after a resize before the first location', () {
    final file = File(
      'third_party/flutter_epub_viewer/lib/assets/webpage/html/epubView.js',
    );
    final src = file.readAsStringSync().replaceAll('\r\n', '\n');

    /// The source from [start] to the next top-level function (or the end).
    String body(String start) {
      final from = src.indexOf(start);
      expect(from, isNonNegative, reason: '$start is missing');
      final next = src.indexOf('\nfunction ', from + start.length);
      return next < 0 ? src.substring(from) : src.substring(from, next);
    }

    test('loadBook registers a resized handler', () {
      expect(body('function loadBook('), contains('rendition.on("resized"'));
    });

    test('the handler returns when there is a location', () {
      expect(
        body('function loadBook('),
        contains('openRendition.location && openRendition.location.start'),
      );
    });

    test('the handler is guarded by the load token', () {
      expect(
        body('function loadBook('),
        contains('loadToken !== currentLoadToken'),
      );
    });

    test('the handler coalesces a burst of resizes', () {
      expect(body('function loadBook('), contains('openRedisplayPending'));
    });

    test('the handler empties the manager queue and resets it', () {
      final load = body('function loadBook(');
      expect(load, contains('queue.clear()'));
      expect(load, contains('queue.running = undefined'));
    });

    test('the handler shows the open target again', () {
      expect(
        body('function loadBook('),
        contains('openRendition.display(openTarget)'),
      );
    });

    test('the resized registration comes after the initial displays', () {
      final load = body('function loadBook(');
      final resized = load.indexOf('rendition.on("resized"');
      final initialCalls = RegExp(r'displayed = rendition\.display\(')
          .allMatches(load)
          .map((m) => m.start)
          .toList();
      expect(resized, isNonNegative);
      expect(initialCalls, isNotEmpty);
      for (final at in initialCalls) {
        expect(at, lessThan(resized));
      }
    });
  });
}
