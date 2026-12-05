import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';

/// Reads the bytes of the page at 0-based [index] of the comic [file]. The
/// default one, `readCbzPage`, does it on another isolate.
typedef CbzPageReadFn = Future<Uint8List> Function(File file, int index);

/// One comic page as an image: the page at 0-based [index] of [file].
///
/// The bytes come from [read], which runs off the UI isolate, and are handed
/// to the engine's decoder. Wrap it in a [ResizeImage] so the page decodes at
/// the screen's size and not at the size it was drawn at.
///
/// Two providers for the same path and index are equal, so the image cache
/// holds a page once.
@immutable
class CbzPageImage extends ImageProvider<CbzPageImage> {
  const CbzPageImage({
    required this.file,
    required this.index,
    required this.read,
  });

  final File file;

  /// The 0-based page.
  final int index;

  final CbzPageReadFn read;

  @override
  Future<CbzPageImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CbzPageImage>(this);

  @override
  ImageStreamCompleter loadImage(
    CbzPageImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: 1.0,
      debugLabel: 'CbzPageImage(${key.file.path}, ${key.index})',
    );
  }

  Future<ui.Codec> _load(CbzPageImage key, ImageDecoderCallback decode) async {
    final Uint8List bytes = await key.read(key.file, key.index);
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
      bytes,
    );
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) {
    return other is CbzPageImage &&
        other.file.path == file.path &&
        other.index == index;
  }

  @override
  int get hashCode => Object.hash(file.path, index);

  @override
  String toString() => 'CbzPageImage(${file.path}, $index)';
}
