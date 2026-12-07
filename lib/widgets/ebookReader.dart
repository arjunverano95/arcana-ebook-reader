import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/reader/open_book.dart';

/// Opens [book] in the reader, or in an error view when it can't be opened.
Future<void> readEbook(Book book) => openBook(book);
