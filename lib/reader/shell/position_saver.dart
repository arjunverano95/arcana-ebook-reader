import 'dart:async';

import 'package:arcana_ebook_reader/reader/shell/reading_position_provisional.dart';
import 'package:flutter/foundation.dart';

/// Saves the reader's position without writing on every page turn.
///
/// [report] keeps the latest position and saves it once reports stop for
/// [debounce]. When reports never stop, it saves after [maxWait]. A save
/// cancels both timers, so a burst of reports gives one save.
///
/// Saves run one at a time, in order. A position equal to the last one saved
/// is not saved again. A save that throws is reported and doesn't stop later
/// saves.
///
/// The owner calls [flush] before [dispose], because [dispose] does not save.
class PositionSaver {
  PositionSaver({
    required this._save,
    this._debounce = const Duration(milliseconds: 600),
    this._maxWait = const Duration(seconds: 1),
  });

  final Future<void> Function(ReadingPosition) _save;
  final Duration _debounce;
  final Duration _maxWait;

  ReadingPosition? _pending;
  ReadingPosition? _lastSaved;
  Timer? _trailingTimer;
  Timer? _maxWaitTimer;
  Future<void> _tail = Future<void>.value();
  bool _disposed = false;

  /// Notes [position] as the latest, and restarts the trailing timer. The
  /// max-wait timer starts only if none is running.
  void report(ReadingPosition position) {
    if (_disposed) return;
    _pending = position;
    _trailingTimer?.cancel();
    _trailingTimer = Timer(_debounce, _fire);
    _maxWaitTimer ??= Timer(_maxWait, _fire);
  }

  /// Saves the pending position now, if there is one, and returns that save's
  /// future. With nothing pending it completes at once.
  Future<void> flush() {
    _cancelTimers();
    return _enqueue();
  }

  /// Completes when no save is in flight.
  Future<void> get idle => _tail;

  /// Cancels the timers. Does not save: call [flush] first.
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _pending = null;
  }

  void _fire() {
    _cancelTimers();
    _enqueue();
  }

  void _cancelTimers() {
    _trailingTimer?.cancel();
    _trailingTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
  }

  Future<void> _enqueue() {
    final ReadingPosition? position = _pending;
    if (position == null) return Future<void>.value();
    _pending = null;
    return _tail = _tail.then((_) => _run(position));
  }

  Future<void> _run(ReadingPosition position) async {
    if (position == _lastSaved) return;
    try {
      await _save(position);
      _lastSaved = position;
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'position saver',
          context: ErrorDescription('while saving the reading position'),
        ),
      );
    }
  }
}
