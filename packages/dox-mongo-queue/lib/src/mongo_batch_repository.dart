import 'package:dox_convert/dox_convert.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_queue/dox_queue.dart';

import 'session_line.dart';
import 'written.dart';

/// Keeps the batches of `Queue.batch()` in the `job_batches` collection, in the
/// MongoDB connection of `QueueConfig.connection`.
///
/// In a `Mongo.transaction()` of that connection, it is a part of the
/// transaction, as the jobs of the batch are.
class MongoBatchRepository implements BatchRepository {
  const MongoBatchRepository();

  /// the collection of the batches
  static const String collection = 'job_batches';

  String get _connection => Queue.config.connection ?? Mongo.defaultName;

  MongoCollection<BsonDocument> get _batches =>
      Mongo.database(_connection).collection(collection);

  /// Runs [command] with the session of the open transaction, or with none.
  Future<R> _run<R>(Future<R> Function(MongoSession? session) command) {
    MongoSession? session = Mongo.session(_connection);
    return SessionLine.run(session, () => command(session));
  }

  @override
  Future<void> create(Batch batch) async {
    // no nulls: $min in cancel() needs a finished_at that is not there
    BsonDocument document = BsonDocument()
      ..setString('_id', batch.id)
      ..setString('name', batch.name)
      ..setInt('total_jobs', batch.totalJobs)
      ..setInt('pending_jobs', batch.pendingJobs)
      ..setInt('failed_jobs', batch.failedJobs)
      ..setString('options', jsonEncode(batch.options))
      ..setDateTime('created_at', batch.createdAt);
    await _run(
      (MongoSession? session) =>
          Written.run(() => _batches.insertOne(document, session: session)),
    );
  }

  @override
  Future<Batch?> find(String id) async => _read(
    await _run(
      (MongoSession? session) => _batches.findOne(_byId(id), session: session),
    ),
  );

  /// One atomic update. Only a count of failed jobs that would go below 0 needs
  /// a second one.
  @override
  Future<Batch?> change(
    String id, {
    int total = 0,
    int pending = 0,
    int failed = 0,
    bool onlyOpen = false,
  }) async {
    BsonDocument open = _byId(id);
    if (onlyOpen) {
      open
        ..setNull('finished_at')
        ..setNull('cancelled_at');
    }
    BsonDocument counts() => BsonDocument()
      ..setInt('total_jobs', total)
      ..setInt('pending_jobs', pending);
    if (failed >= 0) {
      return _update(open, r'$inc', counts()..setInt('failed_jobs', failed));
    }
    BsonDocument where(String test) => BsonDocument()
      ..setString('_id', id)
      ..setDocument('failed_jobs', BsonDocument()..setInt(test, -failed));
    while (true) {
      Batch? batch =
          await _update(
            where(r'$gte'),
            r'$inc',
            counts()..setInt('failed_jobs', failed),
          ) ??
          await _update(
            where(r'$lt'),
            r'$inc',
            counts(),
            set: BsonDocument()..setInt('failed_jobs', 0),
          );
      // both can miss when another worker changed the count between them
      if (batch != null || await find(id) == null) return batch;
    }
  }

  @override
  Future<void> finish(String id, DateTime at) async {
    BsonDocument update = BsonDocument()
      ..setDocument(r'$set', BsonDocument()..setDateTime('finished_at', at));
    await _run(
      (MongoSession? session) => Written.run(
        () => _batches.updateOne(
          _byId(id)..setNull('finished_at'),
          update,
          session: session,
        ),
      ),
    );
  }

  @override
  Future<Batch?> cancel(String id, DateTime at) => _update(
    _byId(id)..setNull('cancelled_at'),
    // keeps the finish time of a batch that has one
    r'$min',
    BsonDocument()..setDateTime('finished_at', at),
    set: BsonDocument()..setDateTime('cancelled_at', at),
  );

  @override
  Future<int> prune(DateTime before, {DateTime? unfinishedBefore}) async {
    BsonDocument finished = BsonDocument()
      ..setDocument('finished_at', _before(before));
    BsonDocument old = finished;
    if (unfinishedBefore != null) {
      old = BsonDocument()
        ..setArray(
          r'$or',
          BsonArray(<BsonValue>[
            finished,
            BsonDocument()
              ..setNull('finished_at')
              ..setDocument('created_at', _before(unfinishedBefore)),
          ]),
        );
    }
    return _run(
      (MongoSession? session) =>
          Written.count(() => _batches.deleteMany(old, session: session)),
    );
  }

  /// The batch after the change, or null when [filter] finds none.
  Future<Batch?> _update(
    BsonDocument filter,
    String operator,
    BsonDocument values, {
    BsonDocument? set,
  }) async {
    BsonDocument update = BsonDocument()..setDocument(operator, values);
    if (set != null) update.setDocument(r'$set', set);
    try {
      return _read(
        await _run(
          (MongoSession? session) => _batches.findOneAndUpdate(
            filter,
            update,
            returnNew: true,
            session: session,
          ),
        ),
      );
    } on MongoWriteException catch (error) {
      // The change is done, only not yet on enough servers. Nobody counts it
      // again, so without this the batch would never end.
      if (error.document case BsonDocument row) return _read(row);
      rethrow;
    }
  }

  static BsonDocument _byId(String id) => BsonDocument()..setString('_id', id);

  static BsonDocument _before(DateTime time) =>
      BsonDocument()..setDateTime(r'$lt', time);

  static Batch? _read(BsonDocument? row) => row == null
      ? null
      : Batch(
          id: row.getString('_id'),
          name: row.getString('name'),
          totalJobs: row.getInt('total_jobs'),
          pendingJobs: row.getInt('pending_jobs'),
          failedJobs: row.getInt('failed_jobs'),
          createdAt: row.getDateTime('created_at').toLocal(),
          cancelledAt: row.getDateTimeOrNull('cancelled_at')?.toLocal(),
          finishedAt: row.getDateTimeOrNull('finished_at')?.toLocal(),
          options: jsonDecode(row.getString('options')) as Map<String, Object?>,
        );
}
