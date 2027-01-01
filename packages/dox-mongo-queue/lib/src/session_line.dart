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

  /// Runs [command] after the ones before it. With no [session] it runs now.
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
      return await command();
    } finally {
      done.complete();
    }
  }
}
