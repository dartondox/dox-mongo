import 'dart:async';

import 'package:dox_core/dox_core.dart'
    show AppConfig, CacheConfig, CacheManager, Dox;
import 'package:dox_core/utils/log_buffer.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_queue/dox_mongo_queue.dart';
import 'package:dox_queue/dox_queue.dart';

import 'mongo_server.dart';

/// One server to test. Its [name] is the name of the MongoDB connection.
class TestStore {
  TestStore(this.name, {required this.isReplicaSet});

  final String name;
  final bool isReplicaSet;

  QueueConfig config({
    Duration retryAfter = const Duration(seconds: 90),
    JobRegistry jobs = const JobRegistry(<JobCodec>[]),
  }) {
    return QueueConfig(
      driver: 'mongo',
      jobs: jobs,
      connection: name,
      retryAfter: retryAfter,
    );
  }

  MongoCollection<BsonDocument> collection(String collection) =>
      Mongo.database(name).collection(collection);

  /// The next [command] is done, and its answer has a write concern error.
  Future<void> failConcernOf(String command, {int code = 64, int times = 1}) =>
      _failPoint(
        BsonDocument()..setInt('times', times),
        BsonDocument()
          ..setArray('failCommands', BsonArray.strings(<String>[command]))
          ..setDocument(
            'writeConcernError',
            BsonDocument()
              ..setInt('code', code)
              ..setString('errmsg', 'waiting for replication timed out'),
          ),
      );

  /// The next [command] is not done: a write conflict with another transaction.
  Future<void> failTransactionOf(String command) => _failPoint(
    BsonDocument()..setInt('times', 1),
    BsonDocument()
      ..setArray('failCommands', BsonArray.strings(<String>[command]))
      ..setInt('errorCode', 112)
      ..setArray(
        'errorLabels',
        BsonArray.strings(<String>[MongoException.transient]),
      ),
  );

  Future<void> _failPoint(BsonDocument mode, BsonDocument data) async {
    await Mongo.client(name)
        .database('admin')
        .runCommand(
          BsonDocument()
            ..setString('configureFailPoint', 'failCommand')
            ..setDocument('mode', mode)
            ..setDocument('data', data),
        );
  }

  /// Deletes all jobs and batches.
  Future<void> reset() async {
    for (String each in <String>['jobs', 'failed_jobs', 'job_batches']) {
      await collection(each).deleteMany(BsonDocument());
    }
  }
}

/// A server with no replica set, and a replica set.
List<TestStore> testStores = <TestStore>[
  TestStore('standalone', isReplicaSet: false),
  TestStore('set', isReplicaSet: true),
];

/// the connection string of each store, after [setUpTestApp]
final Map<String, String> testUrls = <String, String>{};

/// Sets only the Dox app key and config, for `setUp` and `tearDown`.
void setUpTestKey() {
  Dox().initialize(AppConfig(appKey: 'k' * 32, totalIsolate: 1));
  QueueMongo.register();
}

/// Sets up Dox (for the logger) and the servers, once per test file.
Future<void> setUpTestApp() async {
  setUpTestKey();
  for (TestStore store in testStores) {
    String url = '${await MongoTestServer.start(store.isReplicaSet)}/queue';
    testUrls[store.name] = url;
    Mongo.open(MongoConfig(url: url, name: store.name));
  }
}

/// every line the Dox logger writes while [body] runs
Future<String> logOf(FutureOr<void> Function() body) async {
  // older lines must not land in this log
  LogBuffer.flush();
  StringBuffer log = StringBuffer();
  void Function(String) old = LogBuffer.writer;
  LogBuffer.writer = log.write;
  try {
    await body();
    LogBuffer.flush();
  } finally {
    LogBuffer.writer = old;
  }
  return log.toString();
}

/// A new empty cache for `Cache()`, in memory.
Future<void> useTestCache() async {
  Dox().cache = CacheManager(
    const CacheConfig(
      defaultStore: 'memory',
      stores: <String, Map<String, dynamic>>{
        'memory': <String, dynamic>{'driver': 'memory'},
      },
    ),
  );
}
