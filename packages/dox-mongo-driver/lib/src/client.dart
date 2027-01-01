import 'package:dox_io/libc.dart' as c;
import 'package:dox_mongo_driver/src/cursor.dart';
import 'package:dox_mongo_driver/src/database.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';
import 'package:dox_mongo_driver/src/engine/server.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// A MongoDB server, with a pool of connections.
///
/// ```dart
/// MongoClient client = MongoClient.open('mongodb://localhost:27017');
/// MongoCollection<BsonDocument> posts =
///     client.database('blog').collection('posts');
/// await posts.insertOne(BsonDocument()..setString('title', 'Hello'));
/// client.close();
/// ```
///
/// Connections open when they are needed. All isolates that open the same
/// connection string share one pool: `maxPoolSize` is the limit of the process.
final class MongoClient {
  /// The client with the [handle] of a client of this isolate or another one.
  ///
  /// It works also after the isolate that opened it ended without a [close].
  MongoClient.fromHandle(int handle)
    : _server = MongoServer(handle),
      defaultDatabase = null;

  MongoClient._(this._server, this.defaultDatabase);

  /// Opens the server of [url], eg.
  /// `mongodb://user:password@localhost:27017/blog?authSource=admin`. It does
  /// not connect yet: the first command does.
  ///
  /// [requestTimeout] is the longest wait for one command: a free connection,
  /// the connect and the answer. Over it, the command fails with a
  /// `MongoTimeoutException`, and its connection closes. The next batch of a
  /// cursor is a command of its own.
  ///
  /// The option `connectTimeoutMS` has no effect over 15 seconds: a connect
  /// never takes longer.
  ///
  /// Options of the connection string that the driver does not know give a
  /// warning on stderr. A string that is not valid throws a [MongoException].
  factory MongoClient.open(
    String url, {
    Duration requestTimeout = const Duration(seconds: 300),
  }) {
    if (requestTimeout.inMilliseconds < 1) {
      throw ArgumentError.value(
        requestTimeout,
        'requestTimeout',
        'Must be at least 1 ms',
      );
    }
    if (!c.isSupported) {
      throw UnsupportedError('dox_mongo_driver: no sockets for this system');
    }
    MongoSettings settings = MongoSettings.fromUrl(url);
    if (settings.needsLookup || settings.hosts.length > 1) {
      throw const MongoException(
        'only "mongodb://" with one server is supported for now',
      );
    }
    if (settings.writeConcern.nodes == 0) {
      throw const MongoException(Fields.noAnswer);
    }
    MongoPoolSettings pool = MongoPoolSettings(
      settings,
      settings.hosts.single,
      timeout: requestTimeout.inMicroseconds,
    );
    MongoDriver.warn(settings.warnings);
    return MongoClient._(MongoServer(mongo.open(pool)), settings.database);
  }

  final MongoServer _server;

  /// The database in the path of the connection string. Null when it has none,
  /// and after [MongoClient.fromHandle].
  final String? defaultDatabase;

  /// The number of the pool. Send it to another isolate, and use it there with
  /// [MongoClient.fromHandle].
  int get handle => _server.handle;

  MongoDatabase database(String name) => MongoDatabase(_server, name);

  /// Gives back this open of the pool. Running commands finish, and a cursor
  /// with more rows ends with an error. The connections close when the last
  /// client with the same settings closes.
  ///
  /// A cursor that waits for its next rows closes on the server when they come,
  /// if that takes less than 5 seconds.
  ///
  /// Call it in the isolate that opened the client. In another isolate it
  /// closes only the client there. A client of [MongoClient.fromHandle] in the
  /// isolate that opened it also gives back an open.
  void close() {
    MongoCursor.closeAll(_server);
    _server.close();
  }
}
