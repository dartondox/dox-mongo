import 'package:dox_io/libc.dart' as c;
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/change.dart';
import 'package:dox_mongo_driver/src/cursor.dart';
import 'package:dox_mongo_driver/src/database.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';
import 'package:dox_mongo_driver/src/engine/runner.dart';
import 'package:dox_mongo_driver/src/engine/session_state.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/session.dart';
import 'package:dox_mongo_driver/src/topology/topology_watch.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// A MongoDB server or a replica set, with a pool of connections to each
/// server.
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
/// connection string share the pools: `maxPoolSize` is the limit of the process
/// for each server. One small connection more asks each server how it is, and
/// two for a member of a replica set.
///
/// When the primary of a replica set goes away, the commands wait for the next
/// one, for `serverSelectionTimeoutMS` at most.
final class MongoClient {
  /// The client with the [handle] of a client of this isolate or another one.
  ///
  /// Keep the isolate alive that opened it. When that one ended, the handle can
  /// not be used in a new isolate. The isolates that have it already go on.
  MongoClient.fromHandle(int handle)
    : _cluster = Cluster.join(handle),
      defaultDatabase = null;

  MongoClient._(this._cluster, this.defaultDatabase);

  /// Opens the servers of [url], eg.
  /// `mongodb://user:password@localhost:27017/blog?authSource=admin`. It does
  /// not wait for them: the first command does.
  ///
  /// One server of a replica set is enough, as it knows the others. Name more
  /// of them for a start while that one is away. `mongodb+srv://` gets the
  /// servers from DNS. With `directConnection=true` it uses only this server.
  ///
  /// [requestTimeout] is the longest wait for one command: a free connection,
  /// the connect and the answer. Over it, the command fails with a
  /// `MongoTimeoutException`, and its connection closes. The next batch of a
  /// cursor is a command of its own, and so is a retry.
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
    if (settings.writeConcern.nodes == 0) {
      throw const MongoException(Fields.noAnswer);
    }
    int timeout = requestTimeout.inMicroseconds;
    // a wrong tlsCAFile is an error now, and the host does not matter
    mongo.driver.check(
      MongoPoolSettings(settings, const MongoHost(''), timeout: timeout),
    );
    MongoDriver.warn(settings.warnings);
    return MongoClient._(
      Cluster.open('${WatchKey(settings, timeout)}'),
      settings.database,
    );
  }

  final Cluster _cluster;

  /// The database in the path of the connection string. Null when it has none,
  /// and after [MongoClient.fromHandle].
  final String? defaultDatabase;

  /// The number of this client, for all its servers. Send it to another
  /// isolate, and use it there with [MongoClient.fromHandle], while this
  /// isolate lives and the client is open.
  int get handle => _cluster.handle;

  MongoDatabase database(String name) => MongoDatabase(_cluster, name);

  /// The changes in all databases, as they happen. See `MongoCollection.watch`.
  /// The user needs the right to read all databases.
  MongoChangeStream<BsonDocument> watch({
    List<BsonWritable> pipeline = const <BsonWritable>[],
    MongoFullDocument? fullDocument,
    MongoFullDocumentBeforeChange? fullDocumentBeforeChange,
    BsonDocument? resumeAfter,
    BsonDocument? startAfter,
    BsonTimestamp? startAtOperationTime,
    Duration? maxAwaitTime,
    int batchSize = 0,
    String? comment,
    MongoCancelToken? cancelToken,
    MongoSession? session,
  }) => Runner(_cluster, 'admin')
      .of(session)
      .watch<BsonDocument>(
        BsonInt32(1),
        const BsonDocumentCodec(),
        WatchOptions(
          pipeline: pipeline,
          fullDocument: fullDocument,
          fullDocumentBeforeChange: fullDocumentBeforeChange,
          resumeAfter: resumeAfter,
          startAfter: startAfter,
          startAtOperationTime: startAtOperationTime,
          maxAwaitTime: maxAwaitTime,
          batchSize: batchSize,
          comment: comment,
          cancelToken: cancelToken,
          isForAll: true,
        ),
      );

  // ---- sessions ----

  /// A session: commands that belong together. End it with
  /// [MongoSession.end].
  ///
  /// [causalConsistency]: each command sees what the commands before it did,
  /// also when it goes to another server. That needs the read and the write
  /// concern `majority` to hold after the loss of a primary.
  MongoSession startSession({bool causalConsistency = true}) => MongoSession(
    SessionState(_cluster, isOfApp: true, isCausal: causalConsistency),
  );

  /// Runs [body] in a transaction: all its writes come into effect together, or
  /// none of them. It needs a replica set.
  ///
  /// ```dart
  /// await client.transaction((MongoSession session) async {
  ///   await accounts.updateOne(from, take, session: session);
  ///   await accounts.updateOne(to, give, session: session);
  /// });
  /// ```
  ///
  /// Give the session to each command, or it is not a part of the transaction.
  /// An error of [body] aborts it, and comes out of this method.
  ///
  /// The session is only for this run of [body]: a command that comes later
  /// fails.
  ///
  /// [body] can run more than once: eg. when another transaction changed the
  /// same document, or when the primary went away. So it must change nothing
  /// outside of the database. Let the errors of the commands go out of it, or
  /// the driver does not see that it must run again. The driver tries for 120
  /// seconds.
  ///
  /// For the other options see [MongoSession.startTransaction].
  Future<R> transaction<R>(
    Future<R> Function(MongoSession session) body, {
    String? readConcernLevel,
    WriteConcern? writeConcern,
    Duration? maxCommitTime,
  }) async {
    SessionState state = SessionState(_cluster, isOfApp: true, isCausal: true);
    try {
      return await SessionState.repeat<R>(
        () => state = state.next()
          ..start(
            readConcernLevel: readConcernLevel,
            writeConcern: writeConcern,
            maxCommitTime: maxCommitTime,
          ),
        () => body(MongoSession(state)),
      );
    } finally {
      state.end();
    }
  }

  /// Gives back this open of the client. Running commands finish, and a cursor
  /// with more rows ends with an error. A change stream just ends, also one that
  /// waits for a change. The connections close when the last client with the same
  /// settings closes.
  ///
  /// A cursor that waits for its next rows closes on the server when they come,
  /// if that takes less than 5 seconds.
  ///
  /// Call it before the isolate ends: else the pools stay until the process
  /// ends. Their free connections close after `maxIdleTimeMS`, when it is set.
  ///
  /// It is only for this client. The clients of [MongoClient.fromHandle] close
  /// too when all the ones of [MongoClient.open] are closed.
  void close() {
    MongoCursor.closeAll(_cluster);
    _cluster.close();
  }
}
