import 'dart:io';

import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/screens/epub_reader.dart';
import 'package:arcana_ebook_reader/services/database_service.dart';
import 'package:material_ui/material_ui.dart';

Future<void> readEbook(Book book) async {
  if (book.fileType == "epub") {
    _epubViewer(book);
  }

  DatabaseService.updateLastRead(
    book.id,
  ).whenComplete(() => env.bookstore.getBooks());
}

void _epubViewer(Book book) {
  String filePath = book.filePath;
  var epubFile = File(filePath);
  if (epubFile.existsSync()) {
    Navigator.of(env.navigation.navigatorKey.currentContext!).push(
      MaterialPageRoute(
        builder: (context) => EpubReaderScreen(book: book, filePath: filePath),
      ),
    );
  } else {
    showMissingBookFile(env.navigation.navigatorKey.currentContext!, book);
  }
}

@visibleForTesting
void showMissingBookFile(
  BuildContext context,
  Book book, {
  Future<bool> Function(String id) deleteBook = DatabaseService.deleteBook,
  Future<void> Function()? refreshLibrary,
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: const Text("This book's file is missing"),
      action: SnackBarAction(
        label: 'Remove',
        onPressed: () {
          deleteBook(book.id)
              .whenComplete(refreshLibrary ?? () => env.bookstore.getBooks());
        },
      ),
    ),
  );
}
