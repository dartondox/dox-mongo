import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/change.dart';
import 'package:dox_mongo_driver/src/cursor.dart';
import 'package:dox_mongo_driver/src/engine/bulk.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/cursor_command.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';
import 'package:dox_mongo_driver/src/engine/runner.dart';
import 'package:dox_mongo_driver/src/index.dart';
import 'package:dox_mongo_driver/src/results.dart';
import 'package:dox_mongo_driver/src/session.dart';
import 'package:dox_mongo_driver/src/writes.dart';

/// The documents with one name in a database.
///
/// [T] is the type of a document. It is [BsonDocument], until [withCodec] gives
/// the same collection for a class of the app.
///
/// What many methods have:
/// - `filter`: which documents. An empty [BsonDocument] is all of them.
/// - `hint`: the name of the index that the server must use.
/// - `collation`: how texts are compared, eg. `{locale: 'en', strength: 2}`
///   for any case.
/// - `maxTime`: the server stops the command after this time. That is a
///   `MongoServerException` with the code 50.
/// - `comment`: a text for the logs of the server.
/// - `cancelToken`: stops the command, see [MongoCancelToken].
/// - `session`: the command belongs to it, eg. to its transaction. See
///   [MongoSession].
final class MongoCollection<T> {
  /// For the driver. An app has `MongoDatabase.collection`.
  MongoCollection(this._runner, this.name, this._codec);

  final Runner _runner;
  final String name;
  final BsonCodec<T> _codec;

  /// The same collection, with documents of type [R]. They go straight between
  /// BSON and the objects.
  MongoCollection<R> withCodec<R>(BsonCodec<R> codec) =>
      MongoCollection<R>(_runner, name, codec);

  // ---- read ----

  /// The documents that [filter] finds.
  ///
  /// [projection]: which fields, eg. `{title: 1}`. [sort]: eg.
  /// `{created_at: -1}`. [limit]: the most documents, 0 for all. [batchSize]:
  /// how many come in one answer, 0 for the default of the server.
  MongoCursor<T> find(
    BsonWritable filter, {
    BsonWritable? projection,
    BsonWritable? sort,
    int skip = 0,
    int limit = 0,
    int batchSize = 0,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) {
    _notNegative(skip, 'skip');
    _notNegative(limit, 'limit');
    _notNegative(batchSize, 'batchSize');
    CursorCommand<T> command = _find(
      filter,
      projection: projection,
      sort: sort,
      skip: skip,
      limit: limit,
      hint: hint,
      collation: collation,
      maxTime: maxTime,
      comment: comment,
      cancelToken: cancelToken,
    );
    if (batchSize != 0) {
      // with one more than the limit, the server closes the cursor by itself
      int size = batchSize == limit ? limit + 1 : batchSize;
      command.message.writeInt('batchSize', size);
    }
    return _runner
        .of(session)
        .cursor<T>(
          command,
          _codec,
          batchSize: batchSize,
          limit: limit,
          comment: comment,
          token: cancelToken,
        );
  }

  static void _notNegative(int value, String name) {
    if (value < 0) throw ArgumentError.value(value, name, 'Must not be < 0');
  }

  CursorCommand<T> _find(
    BsonWritable filter, {
    required BsonWritable? projection,
    required BsonWritable? sort,
    required int skip,
    required int limit,
    required String? hint,
    required BsonWritable? collation,
    required Duration? maxTime,
    required String? comment,
    required MongoCancelToken? cancelToken,
  }) {
    CursorCommand<T> command = CursorCommand<T>(
      _codec,
      Concern.read,
      cancelToken,
    )..retry = Retry.read;
    _runner.start(command, 'find', name);
    BsonWriter out = command.message;
    Fields.document(out, 'filter', filter);
    Fields.optionalDocument(out, 'projection', projection);
    Fields.optionalDocument(out, 'sort', sort);
    if (skip != 0) out.writeInt('skip', skip);
    if (limit != 0) out.writeInt('limit', limit);
    Fields.options(out, hint, collation, maxTime, comment);
    return command;
  }

  /// The first document that [filter] finds, or null. See [find].
  Future<T?> findOne(
    BsonWritable filter, {
    BsonWritable? projection,
    BsonWritable? sort,
    int skip = 0,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    CursorCommand<T> command = _find(
      filter,
      projection: projection,
      sort: sort,
      skip: skip,
      limit: 1,
      hint: hint,
      collation: collation,
      maxTime: maxTime,
      comment: comment,
      cancelToken: cancelToken,
    );
    command.message.writeBool('singleBatch', true);
    Batch<T> batch = await _runner.of(session).batch(command);
    return batch.rows.isEmpty ? null : batch.rows.first;
  }

  /// Runs the stages of [pipeline], and gives the documents of the last one.
  /// For rows that are not like the documents of this collection, see
  /// [withCodec].
  MongoCursor<T> aggregate(
    List<BsonWritable> pipeline, {
    int batchSize = 0,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) {
    _notNegative(batchSize, 'batchSize');
    return _runner
        .of(session)
        .aggregate<T>(
          BsonString(name),
          _codec,
          pipeline,
          batchSize: batchSize,
          hint: hint,
          collation: collation,
          maxTime: maxTime,
          comment: comment,
          cancelToken: cancelToken,
        );
  }

  /// The changes in this collection, as they happen. It needs a replica set.
  ///
  /// ```dart
  /// await for (MongoChange<BsonDocument> change in posts.watch()) {
  ///   print('${change.operationType.name} ${change.documentKey}');
  /// }
  /// ```
  ///
  /// Use this and not [aggregate] with a `$changeStream` stage: only a
  /// [MongoChangeStream] goes on by itself after the loss of a connection. It
  /// gives the changes that most servers of the set have. So a
  /// `readConcernLevel` in the connection string must be `majority`.
  ///
  /// - [pipeline]: stages for the events, eg. a `$match` of `operationType`.
  ///   They must keep the `_id` of the event.
  /// - [fullDocument] and [fullDocumentBeforeChange]: which whole documents the
  ///   events have.
  /// - [startAfter]: goes on after an event, with the
  ///   [MongoChangeStream.resumeToken] of another stream.
  /// - [startAtOperationTime]: starts with the changes of this time, eg. that of
  ///   [MongoSession.operationTime]. Without one of these two, it starts now.
  /// - [maxAwaitTime]: how long the server waits for a change before it gives an
  ///   empty answer. A change comes at once in any case. The default is one
  ///   second.
  ///
  /// While it waits, a stream uses a connection of a second pool of its server.
  /// So it takes none from the other commands. That pool has `maxPoolSize`
  /// connections too. More streams than that take turns, and each turn can last
  /// one [maxAwaitTime]: with 300 streams on 10 connections, a change can come
  /// 30 seconds late. Then set a higher `maxPoolSize`, or open one stream and
  /// give its events to many listeners. The `requestTimeout` of the client must
  /// be longer than all the turns together.
  MongoChangeStream<T> watch({
    List<BsonWritable> pipeline = const <BsonWritable>[],
    MongoFullDocument? fullDocument,
    MongoFullDocumentBeforeChange? fullDocumentBeforeChange,
    BsonDocument? startAfter,
    BsonTimestamp? startAtOperationTime,
    Duration? maxAwaitTime,
    int batchSize = 0,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => _runner
      .of(session)
      .watch<T>(
        BsonString(name),
        _codec,
        WatchOptions(
          pipeline: pipeline,
          fullDocument: fullDocument,
          fullDocumentBeforeChange: fullDocumentBeforeChange,
          startAfter: startAfter,
          startAtOperationTime: startAtOperationTime,
          maxAwaitTime: maxAwaitTime,
          batchSize: batchSize,
          comment: comment,
          cancelToken: cancelToken,
        ),
      );

  /// How many documents [filter] finds. It looks at each of them, or at an
  /// index. For a fast count of the whole collection, see
  /// [estimatedDocumentCount].
  Future<int> countDocuments(
    BsonWritable filter, {
    int skip = 0,
    int limit = 0,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    List<int> rows = await _runner
        .of(session)
        .aggregate<int>(
          BsonString(name),
          const _CountReader(),
          <BsonWritable>[
            _Match(filter),
            if (skip != 0) BsonDocument()..setInt(r'$skip', skip),
            if (limit != 0) BsonDocument()..setInt(r'$limit', limit),
            BsonDocument()..setDocument(
              r'$group',
              BsonDocument()
                ..setInt('_id', 1)
                ..setDocument('n', BsonDocument()..setInt(r'$sum', 1)),
            ),
          ],
          hint: hint,
          collation: collation,
          maxTime: maxTime,
          comment: comment,
          cancelToken: cancelToken,
        )
        .toList();
    return rows.isEmpty ? 0 : rows.first;
  }

  /// About how many documents the collection has. The server knows the number,
  /// so this is fast. After a crash of the server it can be wrong.
  Future<int> estimatedDocumentCount({
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    CountCommand command = CountCommand(cancelToken);
    _runner.start(command, 'count', name);
    Fields.options(command.message, null, null, maxTime, comment);
    return _runner.of(session).run(command);
  }

  /// Each value of [field] in the documents that [filter] finds, one time.
  Future<List<BsonValue>> distinct(
    String field,
    BsonWritable filter, {
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    DistinctCommand command = DistinctCommand(cancelToken);
    _runner.start(command, 'distinct', name);
    BsonWriter out = command.message..writeString('key', field);
    Fields.document(out, 'query', filter);
    Fields.options(out, null, collation, maxTime, comment);
    return _runner.of(session).run(command);
  }

  // ---- write ----

  /// Adds [document]. Without an `_id`, it gets a new [ObjectId]: see
  /// [MongoInsertResult.insertedId]. The object itself does not change.
  ///
  /// As each write here, it throws a `MongoWriteException` when the server
  /// refuses it, eg. for a duplicate key.
  Future<MongoInsertResult> insertOne(
    T document, {
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    MongoBulkResult result = await _write(
      InsertOne<T>(document),
      comment,
      cancelToken,
      session,
    );
    return MongoInsertResult(result.insertedIds.first);
  }

  /// Adds [documents], in as few commands as the limits of the server allow.
  ///
  /// [ordered]: the first error ends it. Else the server tries all of them, and
  /// the exception has all errors. See `MongoBulkException` for a command that
  /// failed after others.
  ///
  /// The list is copied. The objects in it are not: do not change them until
  /// the future ends.
  Future<MongoInsertManyResult> insertMany(
    List<T> documents, {
    bool ordered = true,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    MongoBulkResult result = await bulkWrite(
      <MongoWrite<T>>[for (T document in documents) InsertOne<T>(document)],
      ordered: ordered,
      comment: comment,
      cancelToken: cancelToken,
      session: session,
    );
    return MongoInsertManyResult(result.insertedIds);
  }

  /// Changes the first document that [filter] finds. See [UpdateOne] for the
  /// options.
  Future<MongoUpdateResult> updateOne(
    BsonWritable filter,
    BsonWritable update, {
    bool upsert = false,
    List<BsonWritable>? arrayFilters,
    String? hint,
    BsonWritable? collation,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => _update(
    UpdateOne<T>(
      filter,
      update,
      upsert: upsert,
      arrayFilters: arrayFilters,
      hint: hint,
      collation: collation,
    ),
    comment,
    cancelToken,
    session,
  );

  /// Changes all documents that [filter] finds. See [UpdateMany] for the
  /// options.
  Future<MongoUpdateResult> updateMany(
    BsonWritable filter,
    BsonWritable update, {
    bool upsert = false,
    List<BsonWritable>? arrayFilters,
    String? hint,
    BsonWritable? collation,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => _update(
    UpdateMany<T>(
      filter,
      update,
      upsert: upsert,
      arrayFilters: arrayFilters,
      hint: hint,
      collation: collation,
    ),
    comment,
    cancelToken,
    session,
  );

  /// Puts [document] in the place of the first one that [filter] finds. The
  /// `_id` stays.
  Future<MongoUpdateResult> replaceOne(
    BsonWritable filter,
    T document, {
    bool upsert = false,
    String? hint,
    BsonWritable? collation,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => _update(
    ReplaceOne<T>(
      filter,
      document,
      upsert: upsert,
      hint: hint,
      collation: collation,
    ),
    comment,
    cancelToken,
    session,
  );

  Future<MongoUpdateResult> _update(
    MongoWrite<T> write,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  ) async {
    MongoBulkResult result = await _write(write, comment, cancelToken, session);
    return MongoUpdateResult(
      matchedCount: result.matchedCount,
      modifiedCount: result.modifiedCount,
      upsertedId: result.upserts.isEmpty ? null : result.upserts.first.id,
    );
  }

  /// Deletes the first document that [filter] finds.
  Future<MongoDeleteResult> deleteOne(
    BsonWritable filter, {
    String? hint,
    BsonWritable? collation,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => _delete(
    DeleteOne<T>(filter, hint: hint, collation: collation),
    comment,
    cancelToken,
    session,
  );

  /// Deletes all documents that [filter] finds.
  Future<MongoDeleteResult> deleteMany(
    BsonWritable filter, {
    String? hint,
    BsonWritable? collation,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => _delete(
    DeleteMany<T>(filter, hint: hint, collation: collation),
    comment,
    cancelToken,
    session,
  );

  Future<MongoDeleteResult> _delete(
    MongoWrite<T> write,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  ) async => MongoDeleteResult(
    (await _write(write, comment, cancelToken, session)).deletedCount,
  );

  Future<MongoBulkResult> _write(
    MongoWrite<T> write,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  ) => bulkWrite(
    <MongoWrite<T>>[write],
    comment: comment,
    cancelToken: cancelToken,
    session: session,
  );

  /// Runs many [writes] of any kind, in as few commands as possible.
  ///
  /// [ordered]: one after the other, and the first error ends it. Else the
  /// order can change, and all of them are tried. They are not a transaction:
  /// the writes before an error stay, see `MongoWriteException.result` and
  /// `MongoBulkException`.
  ///
  /// The list is copied. The objects in it are not: do not change them until
  /// the future ends.
  Future<MongoBulkResult> bulkWrite(
    List<MongoWrite<T>> writes, {
    bool ordered = true,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => Bulk<T>(
    _runner.of(session),
    name,
    _codec,
    writes,
    ordered: ordered,
    comment: comment,
    token: cancelToken,
  ).run();

  /// Changes the first document that [filter] finds, and gives it: as it was
  /// before, or with [returnNew] as it is now. Null: there is none.
  ///
  /// The server does both in one step, so no other write comes between.
  Future<T?> findOneAndUpdate(
    BsonWritable filter,
    BsonWritable update, {
    bool returnNew = false,
    bool upsert = false,
    List<BsonWritable>? arrayFilters,
    BsonWritable? projection,
    BsonWritable? sort,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    ValueCommand<T> command = _modify(filter, cancelToken);
    BsonWriter out = command.message..startDocument('update');
    int start = out.len;
    update.writeFields(out);
    Fields.checkUpdate(out, start, isReplace: false);
    out.end();
    if (returnNew) out.writeBool('new', true);
    if (upsert) out.writeBool('upsert', true);
    Fields.documents(out, 'arrayFilters', arrayFilters);
    Fields.optionalDocument(out, 'fields', projection);
    Fields.optionalDocument(out, 'sort', sort);
    Fields.options(out, hint, collation, maxTime, comment);
    return _runner.of(session).run(command);
  }

  /// Like [findOneAndUpdate], with a whole new [document].
  Future<T?> findOneAndReplace(
    BsonWritable filter,
    T document, {
    bool returnNew = false,
    bool upsert = false,
    BsonWritable? projection,
    BsonWritable? sort,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    ValueCommand<T> command = _modify(filter, cancelToken);
    BsonWriter out = command.message..startDocument('update');
    int start = out.len;
    _codec.write(out, document);
    Fields.checkUpdate(out, start, isReplace: true);
    out.end();
    if (returnNew) out.writeBool('new', true);
    if (upsert) out.writeBool('upsert', true);
    Fields.optionalDocument(out, 'fields', projection);
    Fields.optionalDocument(out, 'sort', sort);
    Fields.options(out, hint, collation, maxTime, comment);
    return _runner.of(session).run(command);
  }

  /// Deletes the first document that [filter] finds, and gives it. Null: there
  /// is none.
  Future<T?> findOneAndDelete(
    BsonWritable filter, {
    BsonWritable? projection,
    BsonWritable? sort,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) async {
    ValueCommand<T> command = _modify(filter, cancelToken);
    BsonWriter out = command.message..writeBool('remove', true);
    Fields.optionalDocument(out, 'fields', projection);
    Fields.optionalDocument(out, 'sort', sort);
    Fields.options(out, hint, collation, maxTime, comment);
    return _runner.of(session).run(command);
  }

  ValueCommand<T> _modify(BsonWritable filter, MongoCancelToken? cancelToken) {
    ValueCommand<T> command = ValueCommand<T>(_codec, cancelToken);
    _runner.start(command, 'findAndModify', name);
    Fields.document(command.message, 'query', filter);
    return command;
  }

  // ---- indexes ----

  /// Makes [indexes], and gives their names. One that is there already is fine.
  Future<List<String>> createIndexes(
    List<MongoIndex> indexes, {
    MongoSession? session,
  }) async {
    ChangeCommand<void> command = ChangeCommand<void>();
    _runner.start(command, 'createIndexes', name);
    Fields.documents(command.message, 'indexes', indexes);
    await _runner.of(session).change(command);
    return <String>[for (MongoIndex index in indexes) index.name];
  }

  /// The indexes as the server has them, eg.
  /// `{v: 2, key: {email: 1}, name: 'email_1', unique: true}`. Empty when there
  /// is no such collection.
  Future<List<BsonDocument>> listIndexes({MongoSession? session}) async {
    CursorCommand<BsonDocument> command = CursorCommand<BsonDocument>(
      const BsonDocumentCodec(),
      Concern.none,
      null,
    );
    _runner.start(command, 'listIndexes', name);
    return _runner.of(session).list(command, const BsonDocumentCodec());
  }

  /// Drops the index with the name [index]. `*` is not allowed: it would be all
  /// of them.
  Future<void> dropIndex(String index, {MongoSession? session}) async {
    if (index == '*') {
      throw ArgumentError.value(index, 'index', 'Must be the name of one');
    }
    ChangeCommand<void> command = ChangeCommand<void>();
    _runner.start(command, 'dropIndexes', name);
    command.message.writeString('index', index);
    await _runner.of(session).change(command);
  }

  /// Drops the collection, with its documents and indexes. It is no error when
  /// there is none.
  Future<void> drop({MongoSession? session}) async {
    ChangeCommand<void> command = ChangeCommand<void>();
    _runner.start(command, 'drop', name);
    await _runner.of(session).change(command, ignoreMissing: true);
  }
}

final class _Match implements BsonWritable {
  const _Match(this._filter);

  final BsonWritable _filter;

  @override
  void writeFields(BsonWriter writer) =>
      Fields.document(writer, r'$match', _filter);
}

/// The one row of `countDocuments`.
final class _CountReader extends RowReader<int> {
  const _CountReader();

  @override
  int read(BsonReader reader) =>
      const BsonDocumentCodec().read(reader).getInt('n');
}
