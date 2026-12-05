import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' show Pdfrx;

/// Flutter runs this before every test file in the tree. path_provider has no
/// plugin under `flutter test`, and the PDF import check's pdfrx start-up asks
/// it for a cache folder, so every PDF import would fail as unreadable. A fixed
/// folder keeps runs from piling up temp folders; it is never deleted.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  Pdfrx.cacheDirectoryPath = (Directory(
    p.join(Directory.systemTemp.path, 'arcana_pdfrx_test_cache'),
  )..createSync(recursive: true)).path;
  await testMain();
}
