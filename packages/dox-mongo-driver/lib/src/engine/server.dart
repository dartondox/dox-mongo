import 'dart:async';

import 'package:dox_io/pool.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/connection.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/handshake.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';

/// The one server of a client: its pool.
///
/// It has only numbers, so it can go to another isolate.
// For replica sets: a client gets many of these, and picks one for each
// command. A cursor keeps the one that it started on.
final class MongoServer {
  MongoServer(this.handle);

  /// The pool, for all isolates.
  final int handle;

  /// The app closed it. Only [runLast] works then.
  bool isClosed = false;

  /// The pool is given back.
  bool _isGone = false;

  /// The cursors that wait for rows now, see [enter].
  int _fetches = 0;

  Timer? _limit;

  /// The longest time from [close] until the pool is given back.
  static const Duration _closeLimit = Duration(seconds: 5);

  Pool get _pool => mongo.find(handle);

  ServerLimits get limits => MongoConnection.limitsOf(_pool);

  /// Runs [command]. All commands come through here, so this is the place for
  /// the retries of a replica set. What a server needs in a command is in
  /// [Command.finish].
  Future<R> run<R>(Command<R> command) {
    if (!isClosed) return runLast(command);
    command.refuse(_closed);
    return command.done.future;
  }

  static const MongoException _closed = MongoException('the client is closed');

  /// Like [run]. It works also after [close], while a cursor waits for rows: to
  /// close that cursor.
  Future<R> runLast<R>(Command<R> command) {
    if (_isGone) {
      command.refuse(_closed);
    } else if (command.isCancelled) {
      command.refuse(mongo.driver.cancelled());
    } else {
      mongo.query(command.pool = _pool, command, const <Object?>[], 0);
    }
    return command.done.future;
  }

  /// A cursor waits for rows. The pool stays until [exit], so that the cursor
  /// can close on the server.
  void enter() => _fetches++;

  void exit() {
    if (--_fetches == 0 && isClosed) _leave();
  }

  void close() {
    if (isClosed) return;
    isClosed = true;
    _fetches == 0 ? _leave() : _limit = Timer(_closeLimit, _leave);
  }

  void _leave() {
    if (_isGone) return;
    _isGone = true;
    _limit?.cancel();
    mongo.close(handle, _pool);
  }
}
