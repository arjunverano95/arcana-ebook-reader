import 'dart:async';

import 'package:arcana_ebook_reader/reader/position/reading_position.dart';
import 'package:arcana_ebook_reader/reader/reader_adapter.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_settings.dart';
import 'package:material_ui/material_ui.dart';

/// A [ReaderAdapter] the shell tests drive by hand: they emit progress, load
/// errors and taps, complete [ready], and read back what the shell asked of it.
class FakeReaderAdapter implements ReaderAdapter {
  FakeReaderAdapter({
    this.extraActions = const <ReaderAction>[],
    this.capabilities = const ReaderCapabilities(
      controls: <ReaderControl>{},
      themeCoversPage: true,
    ),
  });

  final StreamController<ReaderProgress> _progress =
      StreamController<ReaderProgress>.broadcast();
  final StreamController<ReaderLoadError> _loadErrors =
      StreamController<ReaderLoadError>.broadcast();
  final StreamController<ReaderTap> _taps =
      StreamController<ReaderTap>.broadcast();

  /// Complete it to say the first page is on screen.
  final Completer<void> readyCompleter = Completer<void>();

  int nextCalls = 0;
  int previousCalls = 0;
  final List<ReadingPosition> goToCalls = <ReadingPosition>[];
  final List<ReadingSettings> appliedSettings = <ReadingSettings>[];
  bool disposed = false;

  void emitProgress(ReaderProgress progress) => _progress.add(progress);
  void emitLoadError([String message = 'failed']) =>
      _loadErrors.add(ReaderLoadError(message));
  void emitTap(double x, [double y = 0.5]) => _taps.add(ReaderTap(x, y));

  @override
  Widget buildRenderer(BuildContext context) {
    return const SizedBox.expand(key: Key('fake-renderer'));
  }

  @override
  Stream<ReaderProgress> get progress => _progress.stream;

  @override
  Stream<ReaderLoadError> get loadErrors => _loadErrors.stream;

  @override
  Stream<ReaderTap> get taps => _taps.stream;

  @override
  Future<void> get ready => readyCompleter.future;

  @override
  final ReaderCapabilities capabilities;

  @override
  final List<ReaderAction> extraActions;

  @override
  Future<void> goTo(ReadingPosition position) async => goToCalls.add(position);

  @override
  Future<void> next() async => nextCalls++;

  @override
  Future<void> previous() async => previousCalls++;

  @override
  Future<List<ContentsEntry>> contents() async => const <ContentsEntry>[];

  @override
  Future<void> applySettings(ReadingSettings settings) async =>
      appliedSettings.add(settings);

  @override
  void dispose() {
    disposed = true;
    _progress.close();
    _loadErrors.close();
    _taps.close();
  }
}
