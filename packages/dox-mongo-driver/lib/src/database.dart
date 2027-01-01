import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/change.dart';
import 'package:dox_mongo_driver/src/collection.dart';
import 'package:dox_mongo_driver/src/cursor.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/cursor_command.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';
import 'package:dox_mongo_driver/src/engine/runner.dart';
import 'package:dox_mongo_driver/src/session.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';

/// One database. MongoDB makes it with its first collection.
final class MongoDatabase {
  /// For the driver. An app has `MongoClient.database`.
  MongoDatabase(Cluster cluster, this.name) : _runner = Runner(cluster, name);

  final Runner _runner;
  final String name;

  /// The collection [name]. MongoDB makes it with its first document.
  MongoCollection<BsonDocument> collection(String name) =>
      MongoCollection<BsonDocument>(_runner, name, const BsonDocumentCodec());

  /// Runs any command, and gives the answer as it is. Throws a
  /// `MongoServerException` when the server refuses the command.
  ///
  /// The first field is the name of the command, eg. `{ping: 1}`. The driver
  /// adds `$db`.
  Future<BsonDocument> runCommand(
    BsonDocument command, {
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    if (command.isEmpty) {
      throw ArgumentError('The first field of a command is its name');
    }
    Fields.checkConcern(command);
    return _runner
        .of(session)
        .run(DocumentCommand(Concern.none, cancelToken)..copy(name, command));
  }

  /// Runs the stages of [pipeline] on no collection. Its first stage makes the
  /// documents, eg. `$documents` or `$currentOp`.
  MongoCursor<BsonDocument> aggregate(
    List<BsonWritable> pipeline, {
    Duration? maxTime,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => _runner
      .of(session)
      .aggregate<BsonDocument>(
        BsonInt32(1),
        const BsonDocumentCodec(),
        pipeline,
        maxTime: maxTime,
        cancelToken: cancelToken,
      );

  /// The changes in all collections of this database, as they happen. See
  /// [MongoCollection.watch].
  MongoChangeStream<BsonDocument> watch({
    List<BsonWritable> pipeline = const <BsonWritable>[],
    MongoFullDocument? fullDocument,
    MongoFullDocumentBeforeChange? fullDocumentBeforeChange,
    BsonDocument? resumeAfter,
    BsonDocument? startAfter,
    BsonTimestamp? startAtOperationTime,
    Duration? maxAwaitTime,
    int batchSize = 0,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => _runner
      .of(session)
      .watch<BsonDocument>(
        BsonInt32(1),
        const BsonDocumentCodec(),
        WatchOptions(
          pipeline: pipeline,
          fullDocument: fullDocument,
          fullDocumentBeforeChange: fullDocumentBeforeChange,
          resumeAfter: resumeAfter,
          startAfter: startAfter,
          startAtOperationTime: startAtOperationTime,
          maxAwaitTime: maxAwaitTime,
          batchSize: batchSize,
          comment: comment,
          cancelToken: cancelToken,
        ),
      );

  /// The collections and views. [filter]: eg. `{name: 'posts'}`.
  Future<List<MongoCollectionInfo>> listCollections({
    BsonWritable? filter,
    MongoSession? session,
  }) async {
    CursorCommand<MongoCollectionInfo> command =
        CursorCommand<MongoCollectionInfo>(
          const _InfoReader(),
          Concern.none,
          null,
        )..start(name, 'listCollections', BsonInt32(1));
    Fields.optionalDocument(command.message, 'filter', filter);
    return _runner.of(session).list(command, const _InfoReader());
  }

  /// Makes the collection [name]. Only needed for one with [options], eg.
  /// `{capped: true, size: 4096}` or a `validator`.
  Future<void> createCollection(
    String name, {
    BsonWritable? options,
    MongoSession? session,
  }) async {
    BsonWriter copy = BsonWriter(256)..startDocument();
    options?.writeFields(copy);
    copy.end();
    BsonDocument fields = BsonDocument.fromBytes(copy.toBytes());
    Fields.checkConcern(fields);
    // the one in [options] wins over that of the connection string
    ChangeCommand<void> command = ChangeCommand<void>(
      null,
      fields['writeConcern'] == null ? Concern.write : Concern.none,
    );
    _runner.start(command, 'create', name);
    fields.writeFields(command.message);
    await _runner.of(session).change(command);
  }
}

/// One item of [MongoDatabase.listCollections].
final class MongoCollectionInfo {
  const MongoCollectionInfo({
    required this.name,
    required this.type,
    required this.options,
  });

  final String name;

  /// `collection`, `view` or `timeseries`.
  final String type;

  /// What it was made with, eg. a `validator`.
  final BsonDocument options;
}

final class _InfoReader extends RowReader<MongoCollectionInfo> {
  const _InfoReader();

  @override
  MongoCollectionInfo read(BsonReader reader) {
    BsonDocument row = const BsonDocumentCodec().read(reader);
    return MongoCollectionInfo(
      name: row.getString('name'),
      type: row.getStringOrNull('type') ?? 'collection',
      options: row.getDocumentOrNull('options') ?? BsonDocument(),
    );
  }
}
