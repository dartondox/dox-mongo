import 'package:dox_mongo/src/transaction.dart';
import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// Where the models are: a connection string, and a name when the app has more
/// than one.
final class MongoConfig {
  const MongoConfig({
    required this.url,
    this.name = Mongo.defaultName,
    this.database,
    this.requestTimeout = const Duration(seconds: 300),
  });

  /// Eg. `mongodb://localhost:27017/blog`.
  final String url;

  /// For `withConnection()` of a model. Models use [Mongo.defaultName] without
  /// it.
  final String name;

  /// The default is the database in the path of the [url].
  final String? database;

  /// The longest wait for one command, see [MongoClient.open].
  final Duration requestTimeout;
}

/// The open connections of this isolate.
///
/// Open them in the `setup()` of a provider, which runs in each isolate. All
/// isolates that open the same [MongoConfig.url] share one pool.
///
/// ```dart
/// class MongoProvider extends DoxProvider {
///   @override
///   void setup() => Mongo.open(mongoConfig);
///
///   @override
///   void shutdown() => Mongo.close();
/// }
/// ```
abstract final class Mongo {
  static const String defaultName = 'default';

  static final Map<String, (MongoClient, MongoDatabase)> _open =
      <String, (MongoClient, MongoDatabase)>{};

  /// Opens the connection of [config]. The first query connects. One with the
  /// same name that is open closes.
  static void open(MongoConfig config) {
    MongoClient client = MongoClient.open(
      config.url,
      requestTimeout: config.requestTimeout,
    );
    String? database = config.database ?? client.defaultDatabase;
    if (database == null) {
      client.close();
      throw const MongoException(
        'no database: add it to the URL, eg. mongodb://localhost:27017/blog',
      );
    }
    (MongoClient, MongoDatabase)? old = _open[config.name];
    _open[config.name] = (client, client.database(database));
    old?.$1.close();
  }

  /// The database of a connection, for what the models can not do.
  static MongoDatabase database([String name = defaultName]) => _find(name).$2;

  static MongoClient client([String name = defaultName]) => _find(name).$1;

  /// Runs [body] in a transaction: all its writes come into effect together, or
  /// none of them. It needs a replica set.
  ///
  /// ```dart
  /// await Mongo.transaction(() async {
  ///   Order order = await Order().findOrFail(id);
  ///   order.isPaid = true;
  ///   await order.save();
  ///   await Stock()
  ///       .where(StockFields.item, order.item)
  ///       .update(<Change<Stock>>[StockFields.count.increment(-1)]);
  /// });
  /// ```
  ///
  /// All queries of models in [body] are a part of it, also those in hooks.
  /// Those of another [connection] are not. Await each query: one that runs
  /// after the end of [body] throws a [MongoException].
  ///
  /// An error of [body] aborts it, and comes out of this method. So does an
  /// error of a query, also when [body] catches it: the server then aborted the
  /// transaction already.
  ///
  /// [body] can run more than once, eg. when another transaction changed the
  /// same document. So it must change nothing outside of the database. And read
  /// a model in [body] before you calculate with its values, or use
  /// `increment()`: with a model from outside, a second run calculates with the
  /// result of the first one.
  ///
  /// When a run does not come into effect, the models that it wrote are set
  /// back: `exists`, and what `save()`, `update()`, `delete()`, `restore()` and
  /// `refresh()` put into their fields. Values that the app set stay, and so
  /// does the id. Not set back are the times of an insert that failed, and the
  /// fields of an object that had only an id.
  ///
  /// Inside of another transaction of the same [connection], [body] is a part
  /// of that one. An error in it aborts all of it, also when the outer body
  /// catches the error.
  ///
  /// For the other options see [MongoSession.startTransaction].
  static Future<R> transaction<R>(
    Future<R> Function() body, {
    String connection = defaultName,
    String? readConcernLevel,
    WriteConcern? writeConcern,
    Duration? maxCommitTime,
  }) async {
    TransactionRun? outer = TransactionRun.of(connection);
    if (outer != null) return outer.join(body);
    TransactionRun? run;
    try {
      R result = await client(connection).transaction<R>(
        (MongoSession session) {
          run?.undo();
          return (run = TransactionRun(connection, session)).run(body);
        },
        readConcernLevel: readConcernLevel,
        writeConcern: writeConcern,
        maxCommitTime: maxCommitTime,
      );
      run?.committed();
      return result;
    } on Object {
      run?.undo();
      rethrow;
    }
  }

  /// The session of the [transaction] that this code runs in, or null. Give it
  /// to a command of [database], which does not join by itself:
  ///
  /// ```dart
  /// await Mongo.database()
  ///     .collection('logs')
  ///     .insertOne(log, session: Mongo.session());
  /// ```
  ///
  /// Await such a command alone, with no other query at the same time. Do not
  /// catch its errors in the body: the server aborted the transaction then, and
  /// the body would run again and again.
  static MongoSession? session([String name = defaultName]) =>
      (TransactionRun.of(name)?..check())?.session;

  static (MongoClient, MongoDatabase) _find(String name) =>
      _open[name] ??
      (throw StateError(
        'The MongoDB connection "$name" is not open: call Mongo.open() first',
      ));

  /// Closes all connections of this isolate.
  ///
  /// A command that runs now finishes. But `get()` and `cursor()` read a big
  /// result with more than one command: one that needs another command ends
  /// with a [MongoException], and never with only a part of the rows.
  static void close() {
    for ((MongoClient, MongoDatabase) open in _open.values) {
      open.$1.close();
    }
    _open.clear();
  }
}
