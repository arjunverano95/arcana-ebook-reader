import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart' show SqliteException;

/// The outcome of a database call: [DbOk] with its value, or [DbFailure] with
/// a [DbFailureReason] the caller can act on.
sealed class DbResult<T> {
  const DbResult();
}

final class DbOk<T> extends DbResult<T> {
  const DbOk(this.value);

  final T value;

  @override
  String toString() => 'DbOk($value)';
}

final class DbFailure<T> extends DbResult<T> {
  const DbFailure(this.reason, [this.cause]);

  final DbFailureReason reason;

  /// The error that caused the failure, when there was one.
  final Object? cause;

  @override
  String toString() => 'DbFailure(${reason.name}, $cause)';
}

enum DbFailureReason { duplicate, notFound, constraint, unavailable, unknown }

// SQLite result codes, https://sqlite.org/rescode.html.
const _sqliteReadonly = 8;
const _sqliteIoErr = 10;
const _sqliteFull = 13;
const _sqliteCantOpen = 14;
const _sqliteConstraint = 19;
const _sqliteConstraintForeignKey = 787;
const _sqliteConstraintPrimaryKey = 1555;
const _sqliteConstraintUnique = 2067;

/// Maps an error thrown by a database call to a [DbFailureReason].
///
/// A database opened with `NativeDatabase.createInBackground` reports every
/// SQLite error wrapped in a [DriftRemoteException], so that wrapper is
/// unwrapped first.
DbFailureReason dbFailureReasonOf(Object error) {
  var cause = error;
  while (cause is DriftRemoteException) {
    cause = cause.remoteCause;
  }

  if (cause is SqliteException) {
    switch (cause.extendedResultCode) {
      case _sqliteConstraintUnique || _sqliteConstraintPrimaryKey:
        return DbFailureReason.duplicate;
      case _sqliteConstraintForeignKey:
        return DbFailureReason.constraint;
    }
    return switch (cause.resultCode) {
      _sqliteConstraint => DbFailureReason.constraint,
      _sqliteFull ||
      _sqliteIoErr ||
      _sqliteCantOpen ||
      _sqliteReadonly => DbFailureReason.unavailable,
      _ => DbFailureReason.unknown,
    };
  }

  // Drift throws a StateError for a query on a closed database.
  if (cause is StateError) return DbFailureReason.unavailable;

  return DbFailureReason.unknown;
}

/// Runs [action] and returns its value as [DbOk], or the error it threw as a
/// [DbFailure] whose reason comes from [dbFailureReasonOf].
Future<DbResult<T>> guardDb<T>(Future<T> Function() action) async {
  try {
    return DbOk(await action());
  } catch (error) {
    return DbFailure(dbFailureReasonOf(error), error);
  }
}
