# flutter_epub_viewer: local patch

Internal project documentation.

## What

- Package: `flutter_epub_viewer` 2.2.1 from pub.dev (https://pub.dev/packages/flutter_epub_viewer).
- Licence: BSD-3-Clause. `LICENSE` is the package's text, unchanged.

## What is vendored

- `lib/`, `pubspec.yaml` and `LICENSE`, copied unchanged except for the changes below.
- Not vendored: README, CHANGELOG, `analysis_options.yaml`, `example/` and `test/`.

## The changes

### 1. `blockNetworkLoads`

- File: `lib/src/platform/epub_web_view_io.dart`.
- Change: `blockNetworkLoads: true,` is added to the `InAppWebViewSettings`, directly after `selectionGranularity: SelectionGranularity.CHARACTER,`.
- Why: the package builds its settings without `blockNetworkLoads`. `flutter_inappwebview_android` then calls `WebSettings.setBlockNetworkLoads(false)`. On an app without the INTERNET permission, Android throws a SecurityException there, so the reader cannot open a book. Arcana is offline-only and ships without INTERNET. The reader loads its own assets from `file:///android_asset` and loads books by request interception, so it never needs the network.

### 2. Navigation and permission policy

- Files:
  - `lib/src/platform/epub_web_view_policy.dart` (new)
  - `lib/flutter_epub_viewer.dart`
  - `lib/src/platform/epub_web_view_io.dart`
- Change:
  - The new file holds two pure functions, `epubAllowsNavigation` and `epubAllowsPermissionRequest`. It imports nothing from the plugin or `dart:io`.
  - The barrel exports both with `export 'src/platform/epub_web_view_policy.dart' show epubAllowsNavigation, epubAllowsPermissionRequest;`.
  - In `epub_web_view_io.dart` there are three edits:
    - `useShouldOverrideUrlLoading: true,` is added to the settings, after `useShouldInterceptRequest`.
    - `onPermissionRequest` answers DENY, through `epubAllowsPermissionRequest()`.
    - `shouldOverrideUrlLoading` cancels, on Android only, a main-frame navigation that `epubAllowsNavigation` refuses. Other platforms keep allowing everything. A cancelled link is opened nowhere.
- Why: a book is untrusted content. A link in it must not replace the reader page, open a website or hand off to another app, and the page must not be granted camera, microphone or similar permissions. The rules live in a pure file, exported by the barrel, so that the app's tests can check them without a web view: a test can't import a `src/` path.

### 3. `href` and `locationsReady` in the location

- Files:
  - `lib/assets/webpage/html/epubView.js`
  - `lib/src/models/epub_location.dart`
- Change:
  - In `locationPayload`, the `base` object gains `href: location.start.href || null,` and `locationsReady: !!(book.locations && book.locations.length()),`.
  - `EpubLocation` gains `String? href` and `bool locationsReady` (default false). Both are read in `fromJson` (an absent key gives null and false) and written in `toJson`.
- Why:
  - `href` tells the app which chapter a position is in, so it can save and restore a place by chapter when a CFI is stale or missing.
  - `locationsReady` uses the same test as `progressFromCfi` and is taken at the same moment as `progress`. Before the book's locations exist, `progress` is a placeholder 0, and an app that saved it would overwrite the real position. A payload that is built early can arrive after the locations are loaded, so the app can't tell by timing alone.

### 4. `displayError` handler

- Files:
  - `lib/src/epub_viewer.dart`
- Change: `EpubViewer` gains `final VoidCallback? onDisplayError;`. `addJavaScriptHandlers()` registers a `displayError` handler that calls it, next to the `displayed` handler.
- Why: `epubView.js` already calls `callHandler('displayError')` when epub.js fails to display a target, but nothing in Dart listened. With a stale or bad CFI or href no relocation arrives, so the app had no way to know and fall back to another target.

### 5. No touch-up for a touch on a link

- File: `lib/assets/webpage/html/epubView.js`.
- Change: in the iframe's `touchEndHandler`, a touch whose target is inside `a[href]` doesn't call `callFlutterHandler('onTouchUp', …)`. The touch-down is still sent, and the rest of the handler is unchanged.
- Why: epub.js navigates an in-book link itself. The touch-up of the same touch also reached the app, which read it as a tap and turned the page, or toggled the chrome. Only the page knows the touch was on a link. The app treats a touch-down with no touch-up as no tap, and the next touch-down replaces it.

### 6. No inline height on #viewer

- File: `lib/assets/webpage/html/epubView.js`.
- Change: `loadBook` no longer sets `#viewer`'s `style.height` from `window.innerHeight` (the two lines that did are removed). `#viewer` is sized by `swipe.html`'s CSS (`height: 100%`).
- Why: the value was a bare number, so in standards mode it was ignored, except when `innerHeight` was 0. That happens when the WebView has no size yet as the book loads. `0` is a valid length, so `#viewer` kept `height: 0px`, and the body's `align-items: center` put the page half a viewport down, cut off, for the rest of that open. epub.js re-lays out on resize, so with the line gone a zero size at load time is harmless.

### 7. No page turn from a swipe that starts in the system back-gesture band

- Files:
  - `lib/assets/webpage/html/epubView.js`
  - `lib/src/epub_controller.dart`
- Change:
  - `epubView.js` gains `edgeSwipeInsets`, `setEdgeSwipeInsets(left, right)` and `startsInEdgeBand`. `detectSwipe` records `fromEdge` at touchstart and returns early on touchend when it is set.
  - `EpubController.setEdgeSwipeInsets` calls the setter.
- Why: in immersive-sticky mode the side-edge swipe that reveals the system bars reaches the page in full and turned it, so a gesture Back saved the place one page early. A cancelled touch already turned nothing. The app passes the system gesture insets, 0 under 3-button navigation.

## Why it is vendored

The package can't be configured to do any of this from outside. Arcana is offline-only and ships without INTERNET, and the book content it opens is untrusted, so the web view settings and handlers had to change at the source.

## How it's wired

`dependency_overrides` in the app's root `pubspec.yaml`:

```yaml
dependency_overrides:
  flutter_epub_viewer:
    path: third_party/flutter_epub_viewer
```

## On upgrade

1. Copy the new version's `lib/`, `pubspec.yaml` and `LICENSE` over this folder.
2. Re-apply all seven changes above: the `blockNetworkLoads` line, the policy file with its barrel export and the three `epub_web_view_io.dart` edits, the `href` and `locationsReady` fields in `locationPayload` and `EpubLocation`, the `displayError` handler with `onDisplayError`, the link check in `touchEndHandler`, the removal of the `#viewer` height lines in `loadBook`, and the edge-swipe band (`setEdgeSwipeInsets`, `startsInEdgeBand`, the `fromEdge` check in `detectSwipe`, and `EpubController.setEdgeSwipeInsets`).
3. Update the version in this file.
4. Check the patch with:

   `git diff --no-index --ignore-cr-at-eol "<pub cache>/flutter_epub_viewer-<version>" third_party/flutter_epub_viewer`

   It should show only the changes above plus this file, and the files that are not vendored as deletions.
