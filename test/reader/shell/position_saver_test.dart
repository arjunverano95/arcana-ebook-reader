import 'dart:async';

import 'package:arcana_ebook_reader/reader/shell/position_saver.dart';
import 'package:arcana_ebook_reader/reader/shell/reading_position_provisional.dart';
import 'package:flutter_test/flutter_test.dart';

ReadingPosition _at(int n) => ReadingPosition.page(page: n, pageCount: 1000);

void main() {
  group('PositionSaver', () {
    testWidgets('10 positions 50 ms apart give 1 save of the last, after the '
        'debounce', (WidgetTester tester) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async => saved.add(p),
      );
      addTearDown(saver.dispose);

      for (int i = 1; i <= 10; i++) {
        saver.report(_at(i));
        await tester.pump(const Duration(milliseconds: 50));
      }
      // 500 ms since the first report, 50 since the last. Nothing is saved
      // before the 1 s max wait, and the trailing timer (600 ms after the last
      // report, at 1050 ms) has not fired yet.
      await tester.pump(const Duration(milliseconds: 499));
      expect(saved, isEmpty);

      await tester.pump(const Duration(milliseconds: 51));
      expect(saved, <ReadingPosition>[_at(10)]);

      // The save cancelled both timers, so nothing follows it.
      await tester.pump(const Duration(seconds: 5));
      expect(saved, hasLength(1));
    });

    testWidgets('continuous reports every 300 ms still save within the max '
        'wait', (WidgetTester tester) async {
      int elapsedMs = 0;
      int? oldestUnsavedMs;
      final List<int> saveTimes = <int>[];
      final List<int> waits = <int>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async {
          saveTimes.add(elapsedMs);
          waits.add(elapsedMs - oldestUnsavedMs!);
          oldestUnsavedMs = null;
        },
      );
      addTearDown(saver.dispose);

      for (int tick = 0; tick < 30; tick++) {
        if (tick % 3 == 0) {
          oldestUnsavedMs ??= elapsedMs;
          saver.report(_at(tick + 1));
        }
        // The timers fire inside the pump, so the clock moves first.
        elapsedMs += 100;
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(saveTimes.length, greaterThanOrEqualTo(2));
      expect(waits, everyElement(lessThanOrEqualTo(1000)));
      // Saves happened while reports were still arriving, not at the end.
      expect(saveTimes.first, 1000);
    });

    testWidgets('flush saves the pending position at once, and a later timer '
        'does not save it again', (WidgetTester tester) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async => saved.add(p),
      );
      addTearDown(saver.dispose);

      saver.report(_at(1));
      saver.report(_at(2));
      await saver.flush();
      expect(saved, <ReadingPosition>[_at(2)]);

      await tester.pump(const Duration(seconds: 5));
      expect(saved, hasLength(1));
    });

    testWidgets('flush with nothing pending makes no save', (
      WidgetTester tester,
    ) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async => saved.add(p),
      );
      addTearDown(saver.dispose);

      await saver.flush();
      expect(saved, isEmpty);

      saver.report(_at(1));
      await tester.pump(const Duration(seconds: 2));
      await saver.flush();
      expect(saved, hasLength(1));
    });

    testWidgets('a position equal to the last saved one is not saved again', (
      WidgetTester tester,
    ) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async => saved.add(p),
      );
      addTearDown(saver.dispose);

      saver.report(_at(4));
      await tester.pump(const Duration(seconds: 2));
      expect(saved, hasLength(1));

      saver.report(_at(4));
      await tester.pump(const Duration(seconds: 2));
      await saver.flush();
      expect(saved, hasLength(1));

      saver.report(_at(5));
      await tester.pump(const Duration(seconds: 2));
      expect(saved, <ReadingPosition>[_at(4), _at(5)]);
    });

    testWidgets('a throwing save does not stop the next one', (
      WidgetTester tester,
    ) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      int calls = 0;
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async {
          calls++;
          if (calls == 1) throw StateError('disk full');
          saved.add(p);
        },
      );
      addTearDown(saver.dispose);

      saver.report(_at(1));
      await tester.pump(const Duration(seconds: 2));
      expect(calls, 1);
      expect(saved, isEmpty);
      expect(tester.takeException(), isA<StateError>());

      saver.report(_at(2));
      await tester.pump(const Duration(seconds: 2));
      expect(saved, <ReadingPosition>[_at(2)]);
    });

    testWidgets('a failed position is tried again when it is reported again', (
      WidgetTester tester,
    ) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      int calls = 0;
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async {
          calls++;
          if (calls == 1) throw StateError('disk full');
          saved.add(p);
        },
      );
      addTearDown(saver.dispose);

      saver.report(_at(1));
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isA<StateError>());

      saver.report(_at(1));
      await tester.pump(const Duration(seconds: 2));
      expect(saved, <ReadingPosition>[_at(1)]);
    });

    testWidgets('idle completes when no save is in flight', (
      WidgetTester tester,
    ) async {
      final Completer<void> gate = Completer<void>();
      final List<ReadingPosition> saved = <ReadingPosition>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async {
          await gate.future;
          saved.add(p);
        },
      );
      addTearDown(saver.dispose);

      saver.report(_at(1));
      await tester.pump(const Duration(seconds: 2));

      bool idle = false;
      unawaited(saver.idle.then((_) => idle = true));
      await tester.pump();
      expect(idle, isFalse);

      gate.complete();
      await tester.pump();
      expect(idle, isTrue);
      expect(saved, <ReadingPosition>[_at(1)]);
    });

    testWidgets('saves run in order, one at a time', (
      WidgetTester tester,
    ) async {
      final Completer<void> gate = Completer<void>();
      final List<String> log = <String>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async {
          log.add('start ${p.page}');
          if (p.page == 1) await gate.future;
          log.add('end ${p.page}');
        },
      );
      addTearDown(saver.dispose);

      saver.report(_at(1));
      await tester.pump(const Duration(seconds: 2));
      saver.report(_at(2));
      await tester.pump(const Duration(seconds: 2));
      expect(log, <String>['start 1']);

      gate.complete();
      await tester.pump();
      expect(log, <String>['start 1', 'end 1', 'start 2', 'end 2']);
    });

    testWidgets('dispose cancels the timers and makes no save', (
      WidgetTester tester,
    ) async {
      final List<ReadingPosition> saved = <ReadingPosition>[];
      final PositionSaver saver = PositionSaver(
        save: (ReadingPosition p) async => saved.add(p),
      );

      saver.report(_at(1));
      saver.dispose();
      await tester.pump(const Duration(seconds: 5));
      expect(saved, isEmpty);

      saver.report(_at(2));
      await tester.pump(const Duration(seconds: 5));
      expect(saved, isEmpty);
    });
  });
}
