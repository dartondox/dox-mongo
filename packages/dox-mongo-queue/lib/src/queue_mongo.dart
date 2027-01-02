import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_queue/dox_queue.dart';

import 'mongo_batch_repository.dart';
import 'mongo_queue_driver.dart';

/// Turns on the MongoDB parts of dox_queue in this isolate:
/// - the `mongo` driver (`QueueConfig(driver: 'mongo')`),
/// - the `job_batches` store of `Queue.batch()`,
/// - `dispatch(afterCommit: true)` in `Mongo.transaction()`.
///
/// Most apps use [MongoQueueProvider], which calls [register]. Call
/// [register] yourself only in a custom setup, before `Queue.configure()`.
class QueueMongo {
  /// Safe to call more than once.
  static void register() {
    Queue.extend(MongoQueueDriver.driverName, const MongoQueueDriverFactory());
    Queue.useBatches(const MongoBatchRepository());
    Queue.useTransactions(const MongoTransactions());
  }
}

/// `Mongo.transaction()`, for `dispatch(afterCommit: true)`.
///
/// When all queues are in the MongoDB connection of the transaction, a job does
/// not wait in memory for the commit. [MongoQueueDriver] writes it as a part of
/// the transaction. So the commit shows the job to the workers, and an abort
/// drops it. Also a crash right after the commit can not lose it.
///
/// When the app also has another queue, each job waits for the commit with
/// [Mongo.afterCommit].
class MongoTransactions implements QueueTransactions {
  const MongoTransactions();

  /// True in a transaction of the default MongoDB connection, of the one of
  /// `QueueConfig.connection`, or of the one of another mongo queue in
  /// `QueueConfig.connections`.
  @override
  bool get inTransaction => _open().isNotEmpty;

  /// The connections of [inTransaction] that have a transaction here.
  static List<String> _open() {
    QueueConfig main = Queue.config;
    return <String>[
      for (String name in <String>{
        Mongo.defaultName,
        ?main.connection,
        for (QueueConfig queue in main.connections.values)
          if (queue.driver == MongoQueueDriver.driverName) ?queue.connection,
      })
        if (_isOpen(name)) name,
    ];
  }

  static bool _isOpen(String? connection) =>
      Mongo.session(connection ?? Mongo.defaultName) != null;

  /// Pushes the job now, as a part of the transaction, or after the commit.
  // ponytail: dox_queue does not say which queue connection gets the job, so
  // one queue that can not join makes the jobs of all queues wait in memory.
  @override
  Future<void> afterCommit(Future<void> Function() callback) async {
    if (_allJoin()) return callback();
    List<String> open = _open();
    // With two transactions, one in the other, the last commit pushes the job.
    // When one of them aborts, this never gets to 0.
    int left = open.length;
    for (String name in open) {
      await Mongo.afterCommit(() async {
        if (--left == 0) await callback();
      }, connection: name);
    }
  }

  /// Each queue connection writes its jobs as a part of a transaction here.
  static bool _allJoin() {
    QueueConfig main = Queue.config;
    for (QueueConfig queue in <QueueConfig>[main, ...main.connections.values]) {
      if (queue.driver != MongoQueueDriver.driverName ||
          !_isOpen(queue.connection)) {
        return false;
      }
    }
    return true;
  }
}

/// [QueueProvider] with the MongoDB parts of dox_queue turned on. Extend it in
/// `lib/` so the generated container finds it:
/// ```
/// class AppQueueProvider extends MongoQueueProvider {
///   AppQueueProvider() : super(queueConfig);
/// }
/// ```
class MongoQueueProvider extends QueueProvider {
  MongoQueueProvider(super.config);

  @override
  Future<void> setup() async {
    QueueMongo.register();
    await super.setup();
  }
}
