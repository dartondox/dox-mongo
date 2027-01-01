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

  bool isClosed = false;

  Pool get _pool => mongo.find(handle);

  ServerLimits get limits => MongoConnection.limitsOf(_pool);

  /// Runs [command]. All commands come through here, so this is the place for
  /// the retries of a replica set. What a server needs in a command is in
  /// [Command.finish].
  Future<R> run<R>(Command<R> command) {
    if (isClosed) {
      command.refuse(const MongoException('the client is closed'));
    } else if (command.isCancelled) {
      command.refuse(mongo.driver.cancelled());
    } else {
      mongo.query(command.pool = _pool, command, const <Object?>[], 0);
    }
    return command.done.future;
  }

  void close() {
    if (isClosed) return;
    isClosed = true;
    mongo.close(handle, _pool);
  }
}
