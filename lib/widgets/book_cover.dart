import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';

/// A book's cover at 2:3.
///
/// A book with no cover (or one that won't decode) gets a placeholder that
/// shows its title. [width] is the logical width the cover is drawn at, so the
/// image is decoded no wider than it needs: `width` times the device pixel
/// ratio.
///
/// The image provider is keyed on what the cover is (the book's id, its
/// content hash and the byte count), never on the bytes' identity. The store
/// re-reads a row on every change, so a favourite toggle hands over a fresh
/// list of the same bytes, and that must not decode the cover again.
class BookCover extends StatelessWidget {
  const BookCover({super.key, required this.book, required this.width});

  final Book book;

  /// The logical width the cover is laid out at.
  final double width;

  @override
  Widget build(BuildContext context) {
    if (book.coverImageData.isEmpty) {
      return _CoverPlaceholder(title: book.title);
    }
    final double pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: Image(
        image: ResizeImage(
          _CoverImage(book),
          width: math.max(1, (width * pixelRatio).round()),
        ),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (BuildContext context, Object error, StackTrace? trace) {
          return _CoverPlaceholder(title: book.title);
        },
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Spacing space = context.space;
    final TextStyle style = theme.textTheme.titleSmall!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final double lineHeight =
        MediaQuery.textScalerOf(context).scale(style.fontSize ?? 1) *
        (style.height ?? 1);

    return AspectRatio(
      aspectRatio: 2 / 3,
      child: ColoredBox(
        color: theme.colorScheme.surfaceContainerHighest,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            // As many lines as the cover is tall, so a narrow cover at a large
            // text size ends in an ellipsis instead of running out of the box.
            final int lines = math.max(
              1,
              ((constraints.maxHeight - 2 * space.xxs) / lineHeight).floor(),
            );
            return Center(
              child: Padding(
                padding: EdgeInsets.all(space.xxs),
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: lines,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Decodes a book's cover bytes. Mirrors [MemoryImage], but two providers are
/// equal when they are for the same cover, so the image cache keeps one entry
/// however many times the book is re-read.
@immutable
class _CoverImage extends ImageProvider<_CoverImage> {
  _CoverImage(Book book)
    : _id = book.id,
      _contentHash = book.contentHash ?? '',
      _bytes = book.coverImageData;

  final String _id;
  final String _contentHash;
  final List<int> _bytes;

  @override
  Future<_CoverImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_CoverImage>(this);
  }

  @override
  ImageStreamCompleter loadImage(_CoverImage key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _decode(key, decode),
      scale: 1,
      debugLabel: 'BookCover($_id)',
    );
  }

  Future<ui.Codec> _decode(_CoverImage key, ImageDecoderCallback decode) async {
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
      Uint8List.fromList(key._bytes),
    );
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) return false;
    return other is _CoverImage &&
        other._id == _id &&
        other._contentHash == _contentHash &&
        other._bytes.length == _bytes.length;
  }

  @override
  int get hashCode => Object.hash(_id, _contentHash, _bytes.length);

  @override
  String toString() => '_CoverImage($_id, ${_bytes.length} bytes)';
}
