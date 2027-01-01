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
