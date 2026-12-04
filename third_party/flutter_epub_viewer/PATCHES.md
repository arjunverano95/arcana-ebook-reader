# flutter_epub_viewer: local patch

Internal project documentation.

## What

- Package: `flutter_epub_viewer` 2.2.1 from pub.dev (https://pub.dev/packages/flutter_epub_viewer).
- Licence: BSD-3-Clause. `LICENSE` is the package's text, unchanged.

## What is vendored

- `lib/`, `pubspec.yaml` and `LICENSE`, copied unchanged except for the one line below.
- Not vendored: README, CHANGELOG, `analysis_options.yaml`, `example/` and `test/`.

## The one changed line

`blockNetworkLoads: true,` is added to the `InAppWebViewSettings` in `lib/src/platform/epub_web_view_io.dart`, directly after `selectionGranularity: SelectionGranularity.CHARACTER,`.

## Why

The package builds its settings without `blockNetworkLoads`. `flutter_inappwebview_android` then calls `WebSettings.setBlockNetworkLoads(false)`. On an app without the INTERNET permission, Android throws a SecurityException there, so the reader cannot open a book.

Arcana is offline-only and ships without INTERNET. The reader loads its own assets from `file:///android_asset` and loads books by request interception, so it never needs the network.

## How it's wired

`dependency_overrides` in the app's root `pubspec.yaml`:

```yaml
dependency_overrides:
  flutter_epub_viewer:
    path: third_party/flutter_epub_viewer
```

## On upgrade

1. Copy the new version's `lib/`, `pubspec.yaml` and `LICENSE` over this folder.
2. Re-add the `blockNetworkLoads: true,` line as described above.
3. Update the version in this file.
4. Check the patch with:

   `git diff --no-index --ignore-cr-at-eol "<pub cache>/flutter_epub_viewer-<version>" third_party/flutter_epub_viewer`

   It should show the one line plus this file, and the files that are not vendored as deletions.
