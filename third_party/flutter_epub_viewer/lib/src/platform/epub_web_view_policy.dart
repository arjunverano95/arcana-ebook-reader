/// Navigation and permission rules for the reader's web view.
///
/// Pure Dart, with no plugin or `dart:io` import, so the rules can be unit
/// tested without a web view. The handlers in `epub_web_view_io.dart` call it.
library;

/// Whether the reader's web view may perform a navigation to [url].
///
/// The reader page and the book are the only things the web view ever needs.
/// Everything else (a link in a book to a website, a `mailto:` or `intent:`
/// link, a script `javascript:` URL) must not take over the reader, so it is
/// cancelled and opened nowhere.
///
/// Rules, in order:
///
/// * A subframe navigation ([isForMainFrame] false) is always allowed. epub.js
///   renders each chapter in an iframe, and the web view's network block
///   already stops those frames from fetching anything external. Only
///   main-frame navigations are ever cancelled.
/// * A null [url] is not a navigation, so it is allowed.
/// * Allowed: a `file:` URL under `/android_asset/` (the reader's own page),
///   an `https:` URL on [interceptHost] (the book, served by interception),
///   `blob:` and `data:` URLs, and `about:blank` and `about:srcdoc`.
/// * Anything else is cancelled: `http(s)` to any other host, `file:` outside
///   the asset folder, `intent:`, `mailto:`, `tel:`, `javascript:` and every
///   other `about:` page.
bool epubAllowsNavigation(
  Uri? url, {
  required bool isForMainFrame,
  required String interceptHost,
}) {
  if (!isForMainFrame) return true;
  if (url == null) return true;

  switch (url.scheme) {
    case 'file':
      // Normalised, so `/android_asset/../data/x` cannot slip through.
      return url.normalizePath().path.startsWith('/android_asset/');
    case 'https':
      return url.host == interceptHost;
    case 'blob':
    case 'data':
      return true;
    case 'about':
      return url.path == 'blank' || url.path == 'srcdoc';
    default:
      return false;
  }
}

/// Whether the reader's web view may grant a permission request (camera,
/// microphone, protected media and the like) from the page.
///
/// Never. A book is untrusted content and the reader needs none of them.
bool epubAllowsPermissionRequest() => false;
