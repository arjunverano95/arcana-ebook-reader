import 'package:arcana_ebook_reader/env.dart';
import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/import/library_dirs.dart';
import 'package:arcana_ebook_reader/util/log.dart';
import 'package:arcana_ebook_reader/widgets/ebookReader.dart';
import 'package:arcana_ebook_reader/widgets/import_progress_sheet.dart';
import 'package:file_picker/file_picker.dart';

const _tag = 'importBooks';

/// Lets the user pick files and imports them one at a time, with a sheet that
/// shows the progress. One picked file that was added opens in the reader.
/// Otherwise the sheet stays up with a summary of what was added, what was
/// already in the library and what failed. It returns when the import ends,
/// not when the summary is closed. A cancelled picker returns quietly, and
/// nothing here throws to the caller.
Future<void> showImportDialog() async {
  try {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;

    final service = ImportService(
      booksDir: await booksDirectory(),
      convertedDir: await convertedDirectory(),
      addBook: env.bookstore.addBook,
    );
    final navigator = env.navigation.navigatorKey.currentState;
    if (navigator == null) {
      logError(_tag, 'No navigator to show the import progress on');
      await env.bookstore.importFiles(files, service);
    } else {
      await importWithProgress(
        navigator: navigator,
        store: env.bookstore,
        service: service,
        files: files,
        open: readEbook,
      );
    }
    await _clearPickerCache();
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
