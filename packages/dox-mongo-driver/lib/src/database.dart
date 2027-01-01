import 'dart:typed_data';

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
    Fields.checkConcern(command);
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
    CursorCommand<MongoCollectionInfo> command =
        CursorCommand<MongoCollectionInfo>(
          const _InfoReader(),
          Concern.none,
          null,
        )..start(name, 'listCollections', BsonInt32(1));
    Fields.optionalDocument(command.message, 'filter', filter);
    return _runner.list(command, const _InfoReader());
  }

  /// The fields in [out] from [start] on.
  static BsonDocument _fieldsFrom(BsonWriter out, int start) {
    BsonWriter copy = BsonWriter(256)..startDocument();
    copy
      ..bytes(Uint8List.sublistView(out.out, start, out.len))
      ..end();
    return BsonDocument.fromBytes(copy.toBytes());
  }

  /// Makes the collection [name]. Only needed for one with [options], eg.
  /// `{capped: true, size: 4096}` or a `validator`.
  Future<void> createCollection(String name, {BsonWritable? options}) async {
    ChangeCommand<void> command = ChangeCommand<void>();
    _runner.start(command, 'create', name);
    if (options != null) {
      int start = command.message.len;
      options.writeFields(command.message);
      Fields.checkConcern(_fieldsFrom(command.message, start));
    }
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
