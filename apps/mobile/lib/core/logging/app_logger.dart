import 'package:flutter/foundation.dart';

/// Minimal structured logger that omits sensitive fields from output.
///
/// Never log passwords, OTPs, tokens, identity documents, payment credentials,
/// or unnecessary precise location coordinates.
abstract interface class AppLogger {
  void info(String message, {String? scope});
  void warning(String message, {String? scope});
  void error(String message, {String? scope, Object? error});
}

class DebugAppLogger implements AppLogger {
  const DebugAppLogger();

  @override
  void info(String message, {String? scope}) {
    _emit('INFO', message, scope: scope);
  }

  @override
  void warning(String message, {String? scope}) {
    _emit('WARN', message, scope: scope);
  }

  @override
  void error(String message, {String? scope, Object? error}) {
    final suffix = error == null ? '' : ' | errorType=${error.runtimeType}';
    _emit('ERROR', '$message$suffix', scope: scope);
  }

  void _emit(String level, String message, {String? scope}) {
    if (!kDebugMode) {
      return;
    }
    final prefix = scope == null ? level : '$level/$scope';
    debugPrint('[$prefix] $message');
  }
}
