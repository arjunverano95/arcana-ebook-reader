import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:flutter_test/flutter_test.dart';

const String _host = 'flutter-epub-viewer.invalid';

bool _mainFrame(String? url) => epubAllowsNavigation(
  url == null ? null : Uri.parse(url),
  isForMainFrame: true,
  interceptHost: _host,
);

bool _subframe(String url) => epubAllowsNavigation(
  Uri.parse(url),
  isForMainFrame: false,
  interceptHost: _host,
);

void main() {
  group('epubAllowsNavigation, main frame', () {
    const allowed = <String>[
      'file:///android_asset/flutter_assets/packages/flutter_epub_viewer/lib/assets/webpage/html/swipe.html',
      'https://flutter-epub-viewer.invalid/abc123/OEBPS/ch1.xhtml',
      'blob:https://flutter-epub-viewer.invalid/uuid',
      'data:text/html,hi',
      'about:blank',
      'about:srcdoc',
    ];
    for (final url in allowed) {
      test('allows $url', () => expect(_mainFrame(url), isTrue));
    }

    test('allows a null url, which is not a navigation', () {
      expect(_mainFrame(null), isTrue);
    });

    const cancelled = <String>[
      'https://example.com/',
      'http://example.com/x',
      'https://evil.flutter-epub-viewer.invalid.example.com/',
      'file:///data/user/0/x/book.epub',
      'file:///android_asset/../data/user/0/x/book.epub',
      'intent://x#Intent;end',
      'mailto:a@b.c',
      'javascript:alert(1)',
      'about:config',
    ];
    for (final url in cancelled) {
      test('cancels $url', () => expect(_mainFrame(url), isFalse));
    }
  });

  group('epubAllowsNavigation, subframe', () {
    test('allows a blob url', () {
      expect(
        _subframe('blob:https://flutter-epub-viewer.invalid/uuid'),
        isTrue,
      );
    });

    test('never cancels, even an external url', () {
      expect(_subframe('https://example.com/'), isTrue);
    });
  });

  group('epubAllowsPermissionRequest', () {
    test('denies every request', () {
      expect(epubAllowsPermissionRequest(), isFalse);
    });
  });
}
