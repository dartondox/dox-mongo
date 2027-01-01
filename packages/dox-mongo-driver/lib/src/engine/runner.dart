import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/cursor.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/cursor_command.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';
import 'package:dox_mongo_driver/src/engine/session_state.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/session.dart';

/// What the collections and the database share: commands on one database.
final class Runner {
  const Runner(this.cluster, this.database, [this._session]);

  final Cluster cluster;
  final String database;
  final SessionState? _session;

  /// The same one for the commands of [session].
  Runner of(MongoSession? session) => session == null
      ? this
      : Runner(cluster, database, stateOfSession(session));

  static const int _noCollection = 26;

  void start(Command<Object?> command, String name, String collection) =>
      command.start(database, name, BsonString(collection));

  /// See [SessionState.enter].
  int? enter() => _session?.enter();

  Future<R> run<R>(Command<R> command) =>
      cluster.run(command..session = _session);

  /// Runs a command whose rows all come in one batch.
  Future<Batch<T>> batch<T>(CursorCommand<T> command) async {
    Batch<T> batch = await run(command);
    Object? error = batch.error;
    if (error != null) Error.throwWithStackTrace(error, batch.stack!);
    return batch;
  }

  /// All rows of [command]. None when there is no such collection.
  Future<List<T>> list<T>(CursorCommand<T> command, BsonCodec<T> codec) async {
    try {
      command.retry = Retry.read;
      return await cursor<T>(command, codec).toList();
    } on MongoServerException catch (e) {
      if (e.code == _noCollection) return <T>[];
      rethrow;
    }
  }

  /// The cursor that [command] opens.
  MongoCursor<T> cursor<T>(
    CursorCommand<T> command,
    BsonCodec<T> codec, {
    int batchSize = 0,
    int limit = 0,
    String? comment,
    MongoCancelToken? token,
  }) => MongoCursor<T>(
    cluster,
    _session,
    command,
    codec,
    batchSize: batchSize,
    limit: limit,
    comment: comment,
    token: token,
  );

  /// Runs [command], which can have no collection to work on.
  Future<void> change(
    ChangeCommand<void> command, {
    bool ignoreMissing = false,
  }) async {
    try {
      await run(command);
    } on MongoServerException catch (e) {
      if (!ignoreMissing || e.code != _noCollection) rethrow;
    }
  }

  /// [target]: the name of a collection, or 1 for the whole database.
  MongoCursor<T> aggregate<T>(
    BsonValue target,
    BsonCodec<T> codec,
    List<BsonWritable> pipeline, {
    int batchSize = 0,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
  }) {
    bool writes = pipeline.isNotEmpty && _writes(pipeline.last);
    CursorCommand<T> command =
        CursorCommand<T>(
            codec,
            writes ? Concern.both : Concern.read,
            cancelToken,
          )
          ..retry = writes ? Retry.none : Retry.read
          ..start(database, 'aggregate', target);
    BsonWriter out = command.message;
    Fields.documents(out, 'pipeline', pipeline);
    out.startDocument('cursor');
    if (batchSize != 0) out.writeInt('batchSize', batchSize);
    out.end();
    Fields.options(out, hint, collation, maxTime, comment);
    return cursor<T>(
      command,
      codec,
      batchSize: batchSize,
      comment: comment,
      token: cancelToken,
    );
  }

  /// The changes of [target], as in [aggregate].
  MongoChangeStream<T> watch<T>(
    BsonValue target,
    BsonCodec<T> codec,
    WatchOptions options,
  ) =>
      MongoChangeStream<T>(cluster, _session, database, target, codec, options);

  /// [stage] puts its documents into a collection.
  static bool _writes(BsonWritable stage) {
    BsonWriter out = BsonWriter(256)..startDocument();
    stage.writeFields(out);
    out.end();
    BsonReader reader = BsonReader(out.toBytes());
    return reader.next() &&
        (reader.name == r'$out' || reader.name == r'$merge');
  }
}
