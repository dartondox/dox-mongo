import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_queue/dox_queue.dart';

import 'session_line.dart';
import 'written.dart';

/// Keeps jobs in the `jobs` collection and failed jobs in the `failed_jobs`
/// collection, through a connection of `Mongo`.
///
/// `available_at` is the time from which a worker can take a job. A worker
/// takes the oldest one with one `findOneAndUpdate`, which also moves
/// `available_at` to [retryAfter] from now. So two workers never get the same
/// job, and the job of a worker that crashed comes back by itself. One index
/// finds both new and lost jobs.
///
/// A job that is pushed in `Mongo.transaction()` of the same connection is a
/// part of the transaction: workers see it after the commit, and an abort
/// drops it. Times come from the clock of the app, as in all drivers of
/// dox_queue.
class MongoQueueDriver extends QueueDriver implements MultiQueuePop, BulkPush {
  MongoQueueDriver({
    this.connection = Mongo.defaultName,
    this.retryAfter = const Duration(seconds: 90),
    this.queueConnection,
  });

  /// the name in `QueueConfig(driver: 'mongo')`
  static const String driverName = 'mongo';

  static const String jobsCollection = 'jobs';
  static const String failedCollection = 'failed_jobs';

  /// the name of the MongoDB connection, see `MongoConfig.name`
  final String connection;
  final Duration retryAfter;

  /// The name of the queue connection (see `QueueConfig.connections`). A failed
  /// job saves it in `failed_jobs.connection`. Null: the main connection.
  final String? queueConnection;

  MongoDatabase get _database => Mongo.database(connection);

  MongoCollection<BsonDocument> get _failed =>
      _database.collection(failedCollection);

  /// For each open database: the indexes are there, and if the server has
  /// transactions.
  static final Expando<Future<bool>> _ready = Expando<Future<bool>>();

  /// The `jobs` collection, after its index is there.
  ///
  /// MongoDB has no migrations, so the first use in each isolate asks for the
  /// index. When it exists the server does nothing, and many isolates can ask
  /// at the same time. After an error the next use asks again.
  Future<MongoCollection<BsonDocument>> _jobs() async {
    await _hasTransactions();
    return _database.collection(jobsCollection);
  }

  Future<bool> _hasTransactions() async {
    MongoDatabase database = _database;
    try {
      return await (_ready[database] ??= _prepare(database));
    } catch (_) {
      _ready[database] = null;
      rethrow;
    }
  }

  static Future<bool> _prepare(MongoDatabase database) async {
    await database.collection(jobsCollection).createIndexes(<MongoIndex>[
      // the sort of a pop, so the server reads only the job that it gives
      MongoIndex(
        BsonDocument()
          ..setInt('queue', 1)
          ..setInt('available_at', 1)
          ..setInt('_id', 1),
      ),
    ]);
    BsonDocument hello = await database.runCommand(
      BsonDocument()..setInt('hello', 1),
    );
    return hello.contains('setName');
  }

  @override
  Future<void> push(
    JobPayload payload, {
    Duration delay = Duration.zero,
  }) async {
    MongoSession? session = Mongo.session(connection);
    if (session != null) _checkUnique(payload, connection);
    MongoCollection<BsonDocument> jobs = await _jobs();
    BsonDocument document = _document(payload, QueueDriver.now(), delay);
    await SessionLine.run(
      session,
      () => Written.run(() => jobs.insertOne(document, session: session)),
    );
  }

  /// The lock of a unique job is in the cache, which knows nothing of the
  /// transaction. After an abort it would stay, and when the body runs again,
  /// the job would be skipped.
  ///
  /// This is too late to wait for the commit: dox_queue took the lock already.
  /// With [MongoTransactions] it is the same, as dox_queue does not tell it
  /// that the job is unique.
  static void _checkUnique(JobPayload payload, String connection) {
    if (payload.unique == null) return;
    String name = connection == Mongo.defaultName
        ? ''
        : ", connection: '$connection'";
    throw StateError(
      '${payload.job} is a ShouldBeUnique job. Its lock can not be a part of '
      'Mongo.transaction(). Dispatch it after the commit: '
      'Mongo.afterCommit(() => job.dispatch()$name).',
    );
  }

  /// Adds all [payloads], or none. A replica set does it in a transaction. A
  /// server without transactions deletes the jobs again after an error.
  @override
  Future<void> pushAll(List<JobPayload> payloads) async {
    if (payloads.isEmpty) return;
    int now = QueueDriver.now();
    MongoSession? outer = Mongo.session(connection);
    if (outer != null) {
      for (JobPayload payload in payloads) {
        _checkUnique(payload, connection);
      }
    }
    List<BsonDocument> documents = <BsonDocument>[
      for (JobPayload payload in payloads)
        _document(payload, now, Duration.zero),
    ];
    MongoCollection<BsonDocument> jobs = await _jobs();
    if (outer != null) {
      await SessionLine.run(
        outer,
        () => jobs.insertMany(documents, session: outer),
      );
    } else if (await _hasTransactions()) {
      await Written.run(
        () => Mongo.client(connection).transaction<void>(
          (MongoSession session) =>
              jobs.insertMany(documents, session: session),
        ),
      );
    } else {
      await _insertOrUndo(jobs, documents);
    }
  }

  static Future<void> _insertOrUndo(
    MongoCollection<BsonDocument> jobs,
    List<BsonDocument> documents,
  ) async {
    try {
      await Written.run(() => jobs.insertMany(documents));
    } catch (_) {
      try {
        await jobs.bulkWrite(<MongoWrite<BsonDocument>>[
          for (BsonDocument document in documents)
            DeleteOne<BsonDocument>(_byId(document.getObjectId('_id'))),
        ]);
      } on MongoException catch (error) {
        QueueLog.danger('can not delete the jobs of a failed push: $error');
      }
      rethrow;
    }
  }

  /// A new job. The ids of one isolate go up, so they keep the order of jobs
  /// with the same time.
  static BsonDocument _document(JobPayload payload, int now, Duration delay) {
    BsonDocument document = BsonDocument()
      ..setObjectId('_id', ObjectId())
      ..setString('queue', payload.queue)
      ..setString('payload', payload.encode())
      ..setInt('attempts', 0)
      ..setNull('reserved_at')
      ..setDateTime('available_at', _time(now + delay.inMilliseconds))
      ..setDateTime('created_at', _time(now));
    // only to find the locks that clear() must free
    if (payload.unique case String lock) document.setString('unique', lock);
    return document;
  }

  @override
  Future<ReservedJob?> pop(String queue) => popAny(<String>[queue]);

  /// True after a pop of several queues found no job. All loops of the worker
  /// share it. A wrong value costs one round trip, never a missed job.
  bool _wasEmpty = false;

  /// One command for each queue, first queue first, until one has a job. After
  /// a pop that found nothing, one read looks at all queues first: so an idle
  /// worker makes one round trip, also with many queues.
  @override
  Future<ReservedJob?> popAny(List<String> queues) async {
    if (queues.isEmpty) return null;
    MongoCollection<BsonDocument> jobs = await _jobs();
    int now = QueueDriver.now();
    BsonDocument due = BsonDocument()..setDateTime(r'$lte', _time(now));
    if (_wasEmpty && queues.length > 1) {
      BsonDocument? any = await jobs.findOne(
        BsonDocument()
          ..setDocument(
            'queue',
            BsonDocument()..setArray(r'$in', BsonArray.strings(queues)),
          )
          ..setDocument('available_at', due),
        projection: _onlyId,
      );
      if (any == null) return null;
    }
    BsonDocument reserve = BsonDocument()
      ..setDocument(
        r'$set',
        BsonDocument()
          ..setDateTime('reserved_at', _time(now))
          ..setDateTime('available_at', _time(now + retryAfter.inMilliseconds)),
      )
      ..setDocument(r'$inc', BsonDocument()..setInt('attempts', 1));
    for (String queue in queues) {
      BsonDocument? job = await _reserve(
        jobs,
        BsonDocument()
          ..setString('queue', queue)
          ..setDocument('available_at', due),
        reserve,
      );
      if (job != null) {
        _wasEmpty = false;
        int attempts = job.getInt('attempts');
        return ReservedJob(
          JobPayload.decode(job.getString('payload')),
          attempts: attempts,
          ref: (job.getObjectId('_id'), attempts),
        );
      }
    }
    _wasEmpty = true;
    return null;
  }

  static final BsonDocument _onlyId = BsonDocument()..setInt('_id', 1);

  static final BsonDocument _oldest = BsonDocument()
    ..setInt('available_at', 1)
    ..setInt('_id', 1);

  static final BsonDocument _jobFields = BsonDocument()
    ..setInt('payload', 1)
    ..setInt('attempts', 1);

  static Future<BsonDocument?> _reserve(
    MongoCollection<BsonDocument> jobs,
    BsonDocument filter,
    BsonDocument update,
  ) async {
    try {
      return await jobs.findOneAndUpdate(
        filter,
        update,
        returnNew: true,
        sort: _oldest,
        projection: _jobFields,
      );
    } on MongoWriteException catch (error) {
      // The job is reserved, only not yet on enough servers. Without this it
      // would use up a try and not run.
      if (error.document case BsonDocument job) return job;
      rethrow;
    }
  }

  @override
  Future<void> delete(ReservedJob job) async {
    MongoCollection<BsonDocument> jobs = await _jobs();
    await Written.run(() => jobs.deleteOne(_byId(_refOf(job).$1)));
  }

  /// Only when the job is still reserved by this pop. After [clear] it is gone,
  /// and after [retryAfter] another worker can have it.
  @override
  Future<void> release(ReservedJob job, Duration delay) async {
    (ObjectId, int) ref = _refOf(job);
    MongoCollection<BsonDocument> jobs = await _jobs();
    await Written.run(
      () => jobs.updateOne(
        _byId(ref.$1)..setInt('attempts', ref.$2),
        BsonDocument()..setDocument(
          r'$set',
          BsonDocument()
            ..setNull('reserved_at')
            ..setDateTime(
              'available_at',
              _time(QueueDriver.now() + delay.inMilliseconds),
            )
            ..setInt('attempts', job.attempts)
            ..setString('payload', job.payload.encode()),
        ),
      ),
    );
  }

  /// Saves the failed job first: a crash in between gives a copy, not a lost
  /// job. The job id is the `_id`, so a second save replaces the first one.
  @override
  Future<void> fail(ReservedJob job, String error) async {
    JobPayload payload = job.payload;
    BsonDocument failed = BsonDocument()
      ..setString('_id', payload.id)
      ..setString('queue', payload.queue)
      ..setString('payload', payload.withAttempts(job.attempts).encode())
      ..setString('exception', error)
      ..setDateTime('failed_at', _time(QueueDriver.now()))
      // another one for each failure of the job, for retry()
      ..setObjectId('failure_id', ObjectId());
    if (queueConnection case String name) failed.setString('connection', name);
    await Written.run(
      () => _failed.replaceOne(_byJobId(payload.id), failed, upsert: true),
    );
    await delete(job);
  }

  @override
  Future<List<FailedJob>> failed() async => <FailedJob>[
    await for (BsonDocument row in _failed.find(
      BsonDocument(),
      sort: BsonDocument()..setInt('failed_at', 1),
    ))
      FailedJob(
        id: row.getString('_id'),
        queue: row.getString('queue'),
        payload: row.getString('payload'),
        error: row.getString('exception'),
        failedAt: row.getDateTime('failed_at').toLocal(),
      ),
  ];

  /// Pushes the job first, as [fail] does. In a transaction, all of it is a
  /// part of that.
  ///
  /// A worker can take the job at once, and it can fail again before this
  /// deletes the failed job. So it deletes only the failure that it read.
  @override
  Future<bool> retry(String id) async {
    MongoSession? session = Mongo.session(connection);
    BsonDocument? row = await SessionLine.run(
      session,
      () => _failed.findOne(_byJobId(id), session: session),
    );
    if (row == null) return false;
    await push(Queue.retriedPayload(row.getString('payload')));
    await _forget(
      _byJobId(id)..setObjectId('failure_id', row.getObjectId('failure_id')),
    );
    return true;
  }

  @override
  Future<bool> forget(String id) => _forget(_byJobId(id));

  Future<bool> _forget(BsonDocument filter) async {
    MongoSession? session = Mongo.session(connection);
    int deleted = await SessionLine.run(
      session,
      () => Written.count(() => _failed.deleteOne(filter, session: session)),
    );
    return deleted > 0;
  }

  static BsonDocument _byJobId(String id) =>
      BsonDocument()..setString('_id', id);

  @override
  Future<void> flush() async {
    await Written.run(() => _failed.deleteMany(BsonDocument()));
  }

  /// how many unique jobs [clear] deletes with one command
  static const int _page = 1000;

  @override
  Future<int> clear(String queue) async {
    MongoCollection<BsonDocument> jobs = await _jobs();
    int total = 0;
    // The unique jobs go by their id: so a lock is free only after its job is
    // gone, and a job that is pushed now keeps its lock.
    while (true) {
      List<BsonDocument> unique = await jobs
          .find(
            BsonDocument()
              ..setString('queue', queue)
              ..setDocument(
                'unique',
                BsonDocument()..setBool(r'$exists', true),
              ),
            projection: BsonDocument()..setInt('payload', 1),
            limit: _page,
          )
          .toList();
      if (unique.isEmpty) break;
      total += await Written.count(
        () => jobs.deleteMany(
          BsonDocument()..setDocument(
            '_id',
            BsonDocument()..setArray(
              r'$in',
              BsonArray(<BsonValue>[
                for (BsonDocument job in unique) job.getObjectId('_id'),
              ]),
            ),
          ),
        ),
      );
      for (BsonDocument job in unique) {
        await freeUniqueLockOf(job.getString('payload'));
      }
    }
    return total +
        await Written.count(
          () => jobs.deleteMany(
            BsonDocument()
              ..setString('queue', queue)
              ..setDocument(
                'unique',
                BsonDocument()..setBool(r'$exists', false),
              ),
          ),
        );
  }

  @override
  Future<int> pruneFailed(DateTime before) => Written.count(
    () => _failed.deleteMany(
      BsonDocument()
        ..setDocument('failed_at', BsonDocument()..setDateTime(r'$lt', before)),
    ),
  );

  /// The id of the job, and its attempts at the pop.
  static (ObjectId, int) _refOf(ReservedJob job) => job.ref as (ObjectId, int);

  static BsonDocument _byId(ObjectId id) =>
      BsonDocument()..setObjectId('_id', id);

  static DateTime _time(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
}

/// Makes a [MongoQueueDriver] for each queue connection with `driver: 'mongo'`.
/// `QueueMongo.register()` adds it with `Queue.extend('mongo', ...)`.
class MongoQueueDriverFactory implements QueueDriverFactory {
  const MongoQueueDriverFactory();

  @override
  QueueDriver create(QueueConfig config, {String? name}) => MongoQueueDriver(
    connection: config.connection ?? Mongo.defaultName,
    retryAfter: config.retryAfter,
    queueConnection: name,
  );
}
