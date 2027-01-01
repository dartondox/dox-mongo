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
/// A job does not wait in memory for the commit. [MongoQueueDriver] writes it
/// as a part of the transaction. So the commit shows the job to the workers,
/// and an abort drops it. Also a crash right after the commit can not lose it.
///
/// That works only for a job in the MongoDB connection of the transaction. For
/// each other queue [afterCommit] throws: such a job would run too early.
class MongoTransactions implements QueueTransactions {
  const MongoTransactions();

  /// True in a transaction of the default MongoDB connection, or of the one of
  /// `QueueConfig.connection`.
  @override
  bool get inTransaction => _isOpen(null) || _isOpen(Queue.config.connection);

  static bool _isOpen(String? connection) =>
      Mongo.session(connection ?? Mongo.defaultName) != null;

  /// Pushes the job now, as a part of the transaction. Throws a [StateError]
  /// when a queue connection of the app can not do that.
  // ponytail: dox_queue does not say which queue connection gets the job, so
  // all of them must fit. A hook for the commit in dox_mongo would remove this.
  @override
  Future<void> afterCommit(Future<void> Function() callback) async {
    QueueConfig main = Queue.config;
    for (QueueConfig queue in <QueueConfig>[main, ...main.connections.values]) {
      if (queue.driver == MongoQueueDriver.driverName &&
          _isOpen(queue.connection)) {
        continue;
      }
      throw StateError(
        'afterCommit in Mongo.transaction() needs the mongo driver on the '
        'MongoDB connection of the transaction, for all queue connections. '
        'For a mongo queue, remove afterCommit: its jobs are always a part of '
        'the transaction. For another queue (here: ${queue.driver}), dispatch '
        'the job after Mongo.transaction().',
      );
    }
    await callback();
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
