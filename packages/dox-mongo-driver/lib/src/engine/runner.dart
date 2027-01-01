import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/cursor.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/cursor_command.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';
import 'package:dox_mongo_driver/src/engine/server.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/results.dart';

/// What the collections and the database share: commands on one database.
final class Runner {
  const Runner(this.server, this.database);

  final MongoServer server;
  final String database;

  static const int _noCollection = 26;

  void start(Command<Object?> command, String name, String collection) =>
      command.start(database, name, BsonString(collection));

  Future<R> run<R>(Command<R> command) => server.run(command);

  /// Runs a command whose rows all come in one batch.
  Future<Batch<T>> batch<T>(CursorCommand<T> command) async {
    Batch<T> batch = await server.run(command);
    Object? error = batch.error;
    if (error != null) Error.throwWithStackTrace(error, batch.stack!);
    return batch;
  }

  /// All rows of [command]. None when there is no such collection.
  Future<List<BsonDocument>> list(CursorCommand<BsonDocument> command) async {
    try {
      return await MongoCursor<BsonDocument>(
        server,
        command,
        const BsonDocumentCodec(),
      ).toList();
    } on MongoServerException catch (e) {
      if (e.code == _noCollection) return <BsonDocument>[];
      rethrow;
    }
  }

  /// Runs a command that changes a collection, and throws also when only its
  /// write concern failed.
  Future<void> change(
    DocumentCommand command, {
    bool ignoreMissing = false,
  }) async {
    BsonDocument answer;
    try {
      answer = await server.run(command);
    } on MongoServerException catch (e) {
      if (ignoreMissing && e.code == _noCollection) return;
      rethrow;
    }
    BsonDocument? failed = answer.getDocumentOrNull('writeConcernError');
    if (failed == null) return;
    throw MongoWriteException(
      errors: const <MongoWriteError>[],
      concernError: MongoWriteConcernError(
        code: failed.getIntOrNull('code') ?? 0,
        codeName: failed.getStringOrNull('codeName'),
        message: failed.getStringOrNull('errmsg') ?? '',
        details: failed.getDocumentOrNull('errInfo'),
      ),
      result: const MongoBulkResult(),
    );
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
    CursorCommand<T> command = CursorCommand<T>(
      codec,
      pipeline.isNotEmpty && _writes(pipeline.last)
          ? Concern.both
          : Concern.read,
      cancelToken,
    )..start(database, 'aggregate', target);
    BsonWriter out = command.message;
    Fields.documents(out, 'pipeline', pipeline);
    out.startDocument('cursor');
    if (batchSize != 0) out.writeInt('batchSize', batchSize);
    out.end();
    Fields.options(out, hint, collation, maxTime, comment);
    return MongoCursor<T>(
      server,
      command,
      codec,
      batchSize: batchSize,
      comment: comment,
      token: cancelToken,
    );
  }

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
