import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The folder where the app keeps copies of the book files. Not created here.
Future<Directory> booksDirectory() async {
  final support = await getApplicationSupportDirectory();
  return Directory(p.join(support.path, 'books'));
}

/// The folder where converted EPUBs live, named by the formats library's
/// `convertedPathFor(hash, converterVersion, booksDir: <this dir>)`. Not created here.
Future<Directory> convertedDirectory() async {
  final support = await getApplicationSupportDirectory();
  return Directory(p.join(support.path, 'converted'));
}
