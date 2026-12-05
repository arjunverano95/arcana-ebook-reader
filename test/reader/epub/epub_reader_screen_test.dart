import 'dart:async';

import 'package:arcana_ebook_reader/reader/epub/epub_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Opens a route like the reader's: an outer `PopScope(canPop: true)` (the
/// shell's) around the guard.
Future<void> _openReader(
  WidgetTester tester, {
  required ValueNotifier<bool> selected,
  required VoidCallback onClear,
  required List<bool> shellPops,
}) async {
  final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(navigatorKey: navigator, home: const Text('library')),
  );
  unawaited(
    navigator.currentState!.push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => PopScope(
          canPop: true,
          onPopInvokedWithResult: (bool didPop, Object? result) =>
              shellPops.add(didPop),
          child: EpubSelectionBackGuard(
            selected: selected,
            onClear: onClear,
            child: const Text('page'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text('page'), findsOneWidget);
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  group('EpubSelectionBackGuard', () {
    testWidgets('Back with a selection clears it and stays; the next Back '
        'leaves', (WidgetTester tester) async {
      final ValueNotifier<bool> selected = ValueNotifier<bool>(true);
      addTearDown(selected.dispose);
      int cleared = 0;
      final List<bool> shellPops = <bool>[];
      await _openReader(
        tester,
        selected: selected,
        onClear: () {
          cleared++;
          selected.value = false;
        },
        shellPops: shellPops,
      );

      await _back(tester);

      expect(cleared, 1);
      expect(find.text('page'), findsOneWidget);
      expect(find.text('library'), findsNothing);

      await _back(tester);

      expect(cleared, 1);
      expect(find.text('page'), findsNothing);
      expect(find.text('library'), findsOneWidget);
      expect(shellPops, contains(true));
    });

    testWidgets('a selection made after the page opens blocks Back too', (
      WidgetTester tester,
    ) async {
      final ValueNotifier<bool> selected = ValueNotifier<bool>(false);
      addTearDown(selected.dispose);
      int cleared = 0;
      await _openReader(
        tester,
        selected: selected,
        onClear: () {
          cleared++;
          selected.value = false;
        },
        shellPops: <bool>[],
      );

      selected.value = true;
      await tester.pump();
      await _back(tester);

      expect(cleared, 1);
      expect(find.text('page'), findsOneWidget);

      await _back(tester);

      expect(find.text('library'), findsOneWidget);
    });

    testWidgets('with no selection one Back leaves, and clears nothing', (
      WidgetTester tester,
    ) async {
      final ValueNotifier<bool> selected = ValueNotifier<bool>(false);
      addTearDown(selected.dispose);
      int cleared = 0;
      await _openReader(
        tester,
        selected: selected,
        onClear: () => cleared++,
        shellPops: <bool>[],
      );

      await _back(tester);

      expect(cleared, 0);
      expect(find.text('library'), findsOneWidget);
    });

    testWidgets('a selection change leaves the guarded page in place', (
      WidgetTester tester,
    ) async {
      final ValueNotifier<bool> selected = ValueNotifier<bool>(false);
      addTearDown(selected.dispose);
      _Counter.builds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: EpubSelectionBackGuard(
            selected: selected,
            onClear: () {},
            child: const _Counter(),
          ),
        ),
      );
      final Element before = tester.element(find.byType(_Counter));

      selected.value = true;
      await tester.pump();

      expect(tester.element(find.byType(_Counter)), same(before));
      expect(_Counter.builds, 1);
    });
  });
}

class _Counter extends StatelessWidget {
  const _Counter();

  static int builds = 0;

  @override
  Widget build(BuildContext context) {
    builds++;
    return const SizedBox.shrink();
  }
}
