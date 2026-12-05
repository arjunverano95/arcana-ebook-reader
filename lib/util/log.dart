import 'package:flutter/foundation.dart';

/// Logs [message] under [tag] via `debugPrint`, which reaches logcat in release.
void logInfo(String tag, String message) {
  debugPrint('[$tag] $message');
}

/// Logs [error] under [tag], and its [stack] when one is given.
void logError(String tag, Object error, [StackTrace? stack]) {
  debugPrint('[$tag] ERROR $error');
  if (stack != null) {
    debugPrint(stack.toString());
  }
}
