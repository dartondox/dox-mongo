import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/collection.dart';
import 'package:dox_mongo_driver/src/cursor.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/cursor_command.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';
import 'package:dox_mongo_driver/src/engine/runner.dart';
import 'package:dox_mongo_driver/src/engine/server.dart';

/// One database of a server. MongoDB makes it with its first collection.
final class MongoDatabase {
  /// For the driver. An app has `MongoClient.database`.
  MongoDatabase(MongoServer server, this.name) : _runner = Runner(server, name);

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
  }) async {
    if (command.isEmpty) {
      throw ArgumentError('The first field of a command is its name');
    }
    return _runner.run(
      DocumentCommand(Concern.none, cancelToken)..copy(name, command),
    );
  }

  /// Runs the stages of [pipeline] on no collection. Its first stage makes the
  /// documents, eg. `$documents` or `$currentOp`.
  MongoCursor<BsonDocument> aggregate(
    List<BsonWritable> pipeline, {
    Duration? maxTime,
    MongoCancelToken? cancelToken,
  }) => _runner.aggregate<BsonDocument>(
    BsonInt32(1),
    const BsonDocumentCodec(),
    pipeline,
    maxTime: maxTime,
    cancelToken: cancelToken,
  );

  /// The collections and views. [filter]: eg. `{name: 'posts'}`.
  Future<List<MongoCollectionInfo>> listCollections({
    BsonWritable? filter,
  }) async {
    CursorCommand<BsonDocument> command = CursorCommand<BsonDocument>(
      const BsonDocumentCodec(),
      Concern.none,
      null,
    )..start(name, 'listCollections', BsonInt32(1));
    Fields.optionalDocument(command.message, 'filter', filter);
    return <MongoCollectionInfo>[
      for (BsonDocument row in await _runner.list(command))
        MongoCollectionInfo(
          name: row.getString('name'),
          type: row.getStringOrNull('type') ?? 'collection',
          options: row.getDocumentOrNull('options') ?? BsonDocument(),
        ),
    ];
  }

  /// Makes the collection [name]. Only needed for one with [options], eg.
  /// `{capped: true, size: 4096}` or a `validator`.
  Future<void> createCollection(String name, {BsonWritable? options}) async {
    DocumentCommand command = DocumentCommand(Concern.write, null);
    _runner.start(command, 'create', name);
    options?.writeFields(command.message);
    await _runner.change(command);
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
