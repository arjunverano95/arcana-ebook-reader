import 'dart:async';
import 'dart:math' as math;

import 'package:arcana_ebook_reader/import/import_service.dart';
import 'package:arcana_ebook_reader/models/Book.dart';
import 'package:arcana_ebook_reader/stores/bookstore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:material_ui/material_ui.dart';

/// Imports [files] through [service] with a bottom sheet that shows the
/// progress, then the summary. One file that was added closes the sheet and
/// calls [open] with the book. Anything else leaves the summary up for the
/// user to close.
///
/// It returns when the import ends, not when the summary is dismissed, so a
/// caller's own loader can come down underneath the summary. An empty [files],
/// or an import that is already running, returns an empty list and shows
/// nothing.
Future<List<ImportOutcome>> importWithProgress({
  required NavigatorState navigator,
  required Bookstore store,
  required ImportService service,
  required List<PlatformFile> files,
  required Future<void> Function(Book book) open,
}) async {
  if (files.isEmpty || store.isImporting) return const [];

  final theme = Theme.of(navigator.context);
  late final ModalBottomSheetRoute<void> route;
  route = ModalBottomSheetRoute<void>(
    builder: (_) =>
        ImportProgressSheet(store: store, onDone: () => _close(route)),
    capturedThemes: InheritedTheme.capture(
      from: navigator.context,
      to: navigator.context,
    ),
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    useSafeArea: true,
    barrierLabel: MaterialLocalizations.of(navigator.context).scrimLabel,
    modalBarrierColor:
        theme.bottomSheetTheme.modalBarrierColor ??
        theme.colorScheme.scrim.withValues(alpha: 0.32),
  );
  unawaited(navigator.push(route));

  final outcomes = await store.importFiles(files, service);
  if (outcomes case [ImportAdded(:final book)]) {
    _close(route);
    await open(book);
  }
  return outcomes;
}

/// Closes [route] itself, never whatever is on top. A route that is current
/// pops, so it animates out. One with another route above it is removed.
/// Safe to call twice.
void _close(ModalBottomSheetRoute<void> route) {
  final navigator = route.navigator;
  if (navigator == null || !route.isActive) return;
  if (route.isCurrent) {
    navigator.pop();
  } else {
    navigator.removeRoute(route);
  }
}

/// The sheet body: the progress while an import runs, then the summary with
/// the failures. System back is blocked while the import runs.
class ImportProgressSheet extends StatelessWidget {
  const ImportProgressSheet({
    super.key,
    required this.store,
    required this.onDone,
  });

  final Bookstore store;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (_) => PopScope(
        canPop: !store.isImporting,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: store.isImporting
                ? _Progress(
                    done: store.importDone,
                    total: store.importTotal,
                    file: store.importCurrentFile,
                  )
                : _Summary(outcomes: store.importOutcomes, onDone: onDone),
          ),
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({
    required this.done,
    required this.total,
    required this.file,
  });

  final int done;
  final int total;
  final String? file;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = math.min(done + 1, total);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Importing $current of $total', style: theme.textTheme.titleLarge),
        const SizedBox(height: 16),
        LinearProgressIndicator(value: total == 0 ? null : done / total),
        const SizedBox(height: 8),
        Text(
          file ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.outcomes, required this.onDone});

  final List<ImportOutcome> outcomes;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final added = outcomes.whereType<ImportAdded>().length;
    final duplicates = outcomes.whereType<ImportDuplicate>().length;
    final failures = outcomes.whereType<ImportFailed>().toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '$added added · $duplicates already in your library · '
          '${failures.length} couldn\'t be imported',
          style: theme.textTheme.titleLarge,
        ),
        if (failures.isNotEmpty) ...[
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < failures.length; i++) ...[
                    if (i > 0) const SizedBox(height: 16),
                    _FailureRow(failure: failures[i]),
                  ],
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: onDone,
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _FailureRow extends StatelessWidget {
  const _FailureRow({required this.failure});

  final ImportFailed failure;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline, color: theme.colorScheme.error),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(failure.headline, style: theme.textTheme.bodyLarge),
              Text(
                failure.reason,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
