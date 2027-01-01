import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/session_state.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';

/// Commands that belong together: give it as `session` to the methods of a
/// collection or a database.
///
/// ```dart
/// MongoSession session = client.startSession();
/// await posts.insertOne(post, session: session);
/// // this one sees the new post, also on a secondary
/// await posts.findOne(filter, session: session);
/// await session.end();
/// ```
///
/// Use it for one command after the other, in the client and the isolate that
/// made it. For a transaction, `MongoClient.transaction` is the easy way.
final class MongoSession {
  /// For the driver. An app has `MongoClient.startSession`.
  MongoSession(this._state);

  final SessionState _state;

  /// Its name on the servers, as they have it in their log.
  BsonDocument get id => BsonDocument(<(String, BsonValue)>[
    ('id', BsonBinary(_state.server.id, subtype: 4)),
  ]);

  /// The newest `$clusterTime` that it has seen. Null before the first answer
  /// of a replica set.
  BsonDocument? get clusterTime => _state.clusterTime?.document;

  /// The time of its last command on the server. Null before the first answer
  /// of a replica set.
  BsonTimestamp? get operationTime => _state.operationTime;

  /// Takes over [time] of another session. With [advanceOperationTime], the
  /// commands here then see what the other session did.
  void advanceClusterTime(BsonDocument time) =>
      _state.sawCluster(ClusterTime.of(time));

  /// See [advanceClusterTime]. An older [time] does nothing.
  void advanceOperationTime(BsonTimestamp time) => _state.sawOperation(time);

  /// True between [startTransaction] and the commit or abort.
  bool get isInTransaction => _state.isInTransaction;

  /// Starts a transaction: the commands of this session come into effect all
  /// together at [commitTransaction], or not at all. It needs a replica set.
  ///
  /// Its reads go to the primary, also with another `readPreference`.
  ///
  /// [readConcernLevel]: what its reads see, eg. `snapshot`. [writeConcern]:
  /// when the commit is done. Null: those of the connection string.
  /// [maxCommitTime]: the server stops a commit after this time.
  void startTransaction({
    String? readConcernLevel,
    WriteConcern? writeConcern,
    Duration? maxCommitTime,
  }) => _state.start(
    readConcernLevel: readConcernLevel,
    writeConcern: writeConcern,
    maxCommitTime: maxCommitTime,
  );

  /// Ends the transaction, with all its writes.
  ///
  /// An error with the label `MongoException.unknownCommit` does not say if it
  /// is done. Call this again then: it commits only once.
  Future<void> commitTransaction() => _state.commit();

  /// Ends the transaction, with none of its writes.
  Future<void> abortTransaction() => _state.abort();

  /// Gives the session back. A transaction that is open is aborted. Calling it
  /// again does nothing.
  Future<void> end() async {
    if (_state.isInTransaction && !_state.isEnded) await _state.abort();
    _state.end();
  }
}

/// For the driver.
SessionState? stateOfSession(MongoSession? session) => session?._state;
