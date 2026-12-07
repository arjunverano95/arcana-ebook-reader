import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A book for the widget tests. [cover] is the encoded cover; empty means none.
Book testBook({
  String id = 'book-1',
  String title = 'Dune',
  String author = 'Frank Herbert',
  double? progress,
  int favorite = 0,
  List<int> cover = const <int>[],
  String? contentHash = 'hash-1',
}) {
  return Book(
    id: id,
    title: title,
    author: author,
    addedDate: DateTime(2026, 12, 1),
    isFavorite: favorite,
    filePath: '/books/$id.epub',
    fileType: 'epub',
    fileSize: 1024,
    lastReadLocator: '',
    coverImageData: cover,
    progressPercent: progress,
    contentHash: contentHash,
  );
}

/// Pumps [home] in the app theme on a 360 x 800 dp portrait screen, the size
/// the app is locked to, at the given [textScale].
Future<void> pumpBookApp(
  WidgetTester tester,
  Widget home, {
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: brightness == Brightness.light
          ? ThemeMode.light
          : ThemeMode.dark,
      builder: (BuildContext context, Widget? child) {
        return MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
      },
      home: Scaffold(body: home),
    ),
  );
}

/// Real PNG bytes, [width] x [height], drawn and encoded by the engine.
Future<Uint8List> encodePng(
  WidgetTester tester, {
  int width = 40,
  int height = 60,
}) async {
  final Uint8List? bytes = await tester.runAsync(() async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..color = const ui.Color(0xFF336699),
    );
    final ui.Image image = await recorder.endRecording().toImage(width, height);
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}
