import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/import/library_dirs.dart';
import 'package:arcana_ebook_reader/util/log.dart';
import 'package:arcana_ebook_reader/widgets/ebookReader.dart';
import 'package:file_picker/file_picker.dart';

const _tag = 'importBooks';

/// Lets the user pick files and imports them one at a time. A single picked
/// file that was added opens in the reader. A cancelled picker returns quietly,
/// and nothing here throws to the caller.
Future<void> showImportDialog() async {
  try {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;

    final service = ImportService(
      booksDir: await booksDirectory(),
      convertedDir: await convertedDirectory(),
      addBook: env.bookstore.addBook,
    );
    final outcomes = await service.importPicked(files);
    await _clearPickerCache();

    if (outcomes case [ImportAdded(:final book)]) {
      readEbook(book);
    }
  } catch (error, stack) {
    logError(_tag, error, stack);
  }
}

Future<void> _clearPickerCache() async {
  try {
    await FilePicker.clearTemporaryFiles();
  } catch (error, stack) {
    logError(_tag, error, stack);
  }
}
