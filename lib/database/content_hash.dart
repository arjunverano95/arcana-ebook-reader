import 'dart:io';

import 'package:crypto/crypto.dart';

/// The lowercase hex SHA-256 of the whole file at [path], streamed: the
/// duplicate key, the same value K1's `sha256Hex` gives for the same bytes.
///
/// Returns null when the file is missing or cannot be read, and never throws.
/// The schema 1 → 2 migration runs it inside `onUpgrade`, where an uncaught
/// error is stored by drift and rethrown on every later open, which would
/// leave the app unable to open its database at all.
Future<String?> contentHashOfFile(String path) async {
  try {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  } catch (_) {
    return null;
  }
}
