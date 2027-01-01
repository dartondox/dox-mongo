import 'dart:async';

import 'package:dox_mongo/dox_mongo.dart';

/// Internal: runs the commands of a transaction one after the other.
///
/// A session has one command at a time. Without this, the second job of a
/// `Future.wait()` can come to the server before the command that starts the
/// transaction, and then the whole body runs again.
abstract final class SessionLine {
  /// the end of the last command of each session
  static final Expando<Future<void>> _last = Expando<Future<void>>();

  /// The first error of each session. The server aborted the transaction then,
  /// and its next answer would only say so, with the label that the body can
  /// run again.
  static final Expando<(MongoException, StackTrace)> _failure =
      Expando<(MongoException, StackTrace)>();

  /// Runs [command] after the ones before it. With no [session] it runs now.
  /// After an error, all later commands of the session throw the same one.
  static Future<R> run<R>(
    MongoSession? session,
    Future<R> Function() command,
  ) async {
    if (session == null) return command();
    Future<void>? before = _last[session];
    Completer<void> done = Completer<void>();
    _last[session] = done.future;
    try {
      if (before != null) await before;
      if (_failure[session] case (MongoException error, StackTrace stack)) {
        Error.throwWithStackTrace(error, stack);
      }
      return await command();
    } on MongoException catch (error, stack) {
      _failure[session] ??= (error, stack);
      rethrow;
    } finally {
      done.complete();
    }
  }
}
